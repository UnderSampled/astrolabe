extends SceneTree
## Offline generation of the OPTIONAL morph alternates from accepted assets.
##
## Reads the correlation plan (original-index proof, tools/correlate.py) and the
## accepted classic resources; writes generator-owned native resources under
## res://modern/animation-morph/ only:
##   meshes/<group>.mesh.tres   ArrayMesh, one blend shape per further frame mesh
##   morph.animations.res       stepped alternate clips (parity representation)
##   smooth.animations.res      tweened alternate clips (opt-in modernization)
##   actors/<Actor>.tscn        inherited scene of the classic actor scene
## The classic output is never written. User-owned overrides are never written.
##
##   godot --headless --path <preview> --script res://spike/convert.gd -- \
##       --rig <key> [--rig <key>] | --all  [--modes morph,smooth] [--tag <text>]

const Lib := preload("res://spike/morph_lib.gd")

var manifest := {}
var summary := {"rigs": [], "meshes": 0, "clips_morph": 0, "clips_smooth": 0, "checks": {}}
## Opt-in only: let the tweened library also use tolerance-admitted "close"
## groups (base UVs and topology). Off by default: tweening then never alters a
## source keyframe.
var include_close := false

func _init() -> void:
    quit(run())

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var keys: Array[String] = []
    var all := false
    var modes := ["morph", "smooth"]
    var correlation_path := "res://report/correlation.json"
    var report_path := "res://report/convert.json"
    var tag := ""
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig":
                keys.append(args[i + 1]); i += 1
            "--all": all = true
            "--modes":
                modes = Array(args[i + 1].split(",")); i += 1
            "--correlation":
                correlation_path = args[i + 1]; i += 1
            "--report":
                report_path = args[i + 1]; i += 1
            "--tag":
                tag = args[i + 1]; i += 1
            "--include-close": include_close = true
        i += 1
    var started := Time.get_ticks_msec()
    var correlation: Dictionary = Lib.read_json(correlation_path)
    var previous: Variant = Lib.read_json(Lib.OUT_ROOT + "/manifest.json") if FileAccess.file_exists(Lib.OUT_ROOT + "/manifest.json") else null
    manifest = {
        "generator": Lib.GENERATOR,
        "generator_version": Lib.GENERATOR_VERSION,
        "godot": Engine.get_version_info().string,
        "tag": tag,
        "options": {"modes": modes, "close_tolerances": correlation.close_tolerances, "dropped": correlation.dropped, "tween_uses_close_groups": include_close},
        "correlation_rule": correlation.rule,
        "assets": {},
    }
    for rig in correlation.rigs:
        if (rig.groups as Array).is_empty(): continue
        if not all and not keys.has(rig.key): continue
        var result := convert_rig(rig, modes)
        if result.has("error"):
            push_error("convert: %s: %s" % [rig.key, result.error])
            return 1
        summary.rigs.append(result)
    # Assets a previous generation owned and this one no longer produces are
    # removed only if they still match what the generator wrote; nothing outside
    # the generator's own manifest is ever deleted.
    var removed := []
    var kept_modified := []
    if previous is Dictionary:
        for id in previous.assets:
            if manifest.assets.has(id): continue
            var old_path: String = previous.assets[id].path
            if not FileAccess.file_exists(old_path): continue
            # Only whole-rig regenerations retire files; a partial run leaves the rest alone.
            if not all and not selected_rig_owns(old_path, summary.rigs):
                manifest.assets[id] = previous.assets[id]
                continue
            if Lib.sha256(old_path) == previous.assets[id].sha256:
                DirAccess.remove_absolute(ProjectSettings.globalize_path(old_path))
                removed.append(old_path)
            else:
                kept_modified.append(old_path)
    manifest["retired"] = removed
    manifest["kept_locally_modified"] = kept_modified
    Lib.write_json(Lib.OUT_ROOT + "/manifest.json", manifest)
    summary["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
    summary["retired"] = removed
    summary["kept_locally_modified"] = kept_modified
    Lib.write_json(report_path, summary)
    print("convert: %d rigs, %d morph meshes, %d morph clips, %d smooth clips in %.1f s" % [summary.rigs.size(), summary.meshes, summary.clips_morph, summary.clips_smooth, summary.seconds])
    return 0

func selected_rig_owns(path: String, rigs: Array) -> bool:
    for rig in rigs:
        if path.begins_with(str(rig.directory) + "/"): return true
    return false

func record(path: String, kind: String, signature: String, inputs: Array) -> void:
    var hashes := {}
    for input in inputs:
        hashes[input] = Lib.sha256(input)
    manifest.assets[path.trim_prefix(Lib.OUT_ROOT + "/")] = {
        "kind": kind,
        "path": path,
        "sha256": Lib.sha256(path),
        "bytes": FileAccess.get_file_as_bytes(path).size(),
        "signature": signature,
        "inputs": hashes,
    }

func convert_rig(rig: Dictionary, modes: Array) -> Dictionary:
    var started := Time.get_ticks_msec()
    var library_path: String = rig.library
    var relative := library_path.trim_prefix("res://generated/hype/").get_base_dir()
    var directory := Lib.OUT_ROOT + "/" + relative
    var result := {"key": rig.key, "family": rig.family, "level": rig.level, "directory": directory, "groups": [], "actors": []}

    # 1. Morph meshes.
    var group_by_id := {}
    for group in rig.groups:
        group_by_id[group.id] = group
    var mesh_paths := {}
    for group in rig.groups:
        if group.kind != "exact" and not include_close: continue
        if group.has("same_as"):
            mesh_paths[group.id] = mesh_paths[group.same_as]
            continue
        var built := build_mesh(group, directory)
        if built.has("error"): return {"error": "%s: %s" % [group.id, built.error]}
        mesh_paths[group.id] = built.path
        result.groups.append(built)
        summary.meshes += 1

    # 2. Alternate clips.
    var library := load(library_path) as AnimationLibrary
    if library == null: return {"error": "cannot load " + library_path}
    var nodes := group_nodes(rig)
    var libraries := {}
    for mode in modes:
        libraries[mode] = AnimationLibrary.new()
    var clip_stats := {"classic_clips": 0, "morph": 0, "smooth": 0, "morph_tracks_added": 0, "smooth_tracks": 0, "classic_tracks": 0}
    var names := library.get_animation_list()
    names.sort()
    var signature_lines := {"morph": PackedStringArray(), "smooth": PackedStringArray()}
    for name in names:
        var classic := library.get_animation(name)
        clip_stats.classic_clips += 1
        for mode in modes:
            var alternate := build_clip(classic, rig, nodes, mode, signature_lines[mode])
            if alternate == null: continue
            (libraries[mode] as AnimationLibrary).add_animation(name, alternate)
            clip_stats[mode] += 1
            if mode == "morph":
                clip_stats.morph_tracks_added += alternate.get_track_count() - classic.get_track_count()
                clip_stats.classic_tracks += classic.get_track_count()
            else:
                clip_stats.smooth_tracks += alternate.get_track_count()
    var library_paths := {}
    for mode in modes:
        var path := "%s/%s.animations.res" % [directory, mode]
        if (libraries[mode] as AnimationLibrary).get_animation_list().is_empty(): continue
        if Lib.save_resource(libraries[mode], path, ResourceSaver.FLAG_COMPRESS) != OK:
            return {"error": "cannot save " + path}
        library_paths[mode] = path
        var inputs := [library_path]
        record(path, "animation-library", "\n".join(signature_lines[mode]).sha256_text().substr(0, 20), inputs)
    summary.clips_morph += clip_stats.morph
    summary.clips_smooth += clip_stats.smooth
    result["clips"] = clip_stats
    result["libraries"] = library_paths

    # 3. One inherited scene per classic actor scene of this rig.
    for actor_path in rig.actors:
        var written := write_actor_scene(actor_path, directory, rig, nodes, mesh_paths, library_paths)
        if written.has("error"): return {"error": written.error}
        result.actors.append(written)
    result["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
    return result

## ArrayMesh with the group's base frame as the surface data and every further
## frame as a blend shape. NORMALIZED mode with absolute shape data: at one
## shape's weight 1 the GPU evaluates 0 * base + 1 * shape, the frame itself.
##
## Surfaces are assembled from the accepted meshes' STORED buffers, not from
## decoded arrays: Godot packs normals/tangents into 16-bit octahedral pairs, and
## decoding then re-encoding them moves some by one step. Copying the stored
## 12-byte position and 8-byte normal/tangent records keeps base and shapes
## bit-identical to the frame meshes they come from.
const POSITION_BYTES := 12
const NORMAL_TANGENT_BYTES := 8
const ATTRIBUTE_BYTES := 28  # colour u32, UV 2 x f32, CUSTOM0 4 x f32

func build_mesh(group: Dictionary, directory: String) -> Dictionary:
    var base := load(group.base.mesh) as ArrayMesh
    if base == null: return {"error": "cannot load base mesh"}
    if base.get_surface_count() != (group.surfaces as Array).size():
        return {"error": "surface count differs from the source model"}
    var frames: Array[ArrayMesh] = []
    for shape in group.shapes:
        var frame := load(shape.mesh) as ArrayMesh
        if frame == null or frame.get_surface_count() != base.get_surface_count():
            return {"error": "shape %s does not match the base surfaces" % shape.name}
        frames.append(frame)
    var bounds := base.get_aabb()
    var checks := {"uv_differing_corners": 0, "uv_max_delta": 0.0, "color_differing": 0, "custom_differing": 0, "max_position_delta": 0.0}
    var vertex_total := 0
    var base_stored: Array = base.get("_surfaces")
    var stored := []
    for surface in base.get_surface_count():
        var plan: Dictionary = group.surfaces[surface]
        var source: Dictionary = base_stored[surface]
        var count := int(source.vertex_count)
        if str(source.name) != plan.name or count != int(plan.vertices):
            return {"error": "surface %d is not the planned %s" % [surface, plan.name]}
        if source.has("index_data") or int(source.primitive) != Mesh.PRIMITIVE_TRIANGLES:
            return {"error": "unexpected indexed or non-triangle surface"}
        var vertex_data: PackedByteArray = source.vertex_data
        var attribute_data: PackedByteArray = source.attribute_data
        if vertex_data.size() != count * (POSITION_BYTES + NORMAL_TANGENT_BYTES) or attribute_data.size() != count * ATTRIBUTE_BYTES:
            return {"error": "surface %d has an unexpected stored layout" % surface}
        vertex_total += count
        var blend := PackedByteArray()
        for index in frames.size():
            var shape: Dictionary = group.shapes[index]
            var other: Dictionary = frames[index].get("_surfaces")[surface]
            if str(other.name) != plan.name: return {"error": "shape surface name differs"}
            if int(other.format) != int(source.format) or int(other.vertex_count) != count:
                return {"error": "shape surface format or vertex count differs"}
            if other.get("material") != source.get("material"): return {"error": "shape material differs"}
            var map: Array = shape.corner_map[surface].corners
            if map.size() != count: return {"error": "corner map length differs"}
            var other_vertices: PackedByteArray = other.vertex_data
            var other_attributes: PackedByteArray = other.attribute_data
            var block := PackedByteArray()
            block.resize(count * (POSITION_BYTES + NORMAL_TANGENT_BYTES))
            for corner in count:
                var from := int(map[corner])
                for byte in POSITION_BYTES:
                    block[corner * POSITION_BYTES + byte] = other_vertices[from * POSITION_BYTES + byte]
                var normal_to := count * POSITION_BYTES + corner * NORMAL_TANGENT_BYTES
                var normal_from := count * POSITION_BYTES + from * NORMAL_TANGENT_BYTES
                for byte in NORMAL_TANGENT_BYTES:
                    block[normal_to + byte] = other_vertices[normal_from + byte]
                var moved := Vector3(other_vertices.decode_float(from * 12), other_vertices.decode_float(from * 12 + 4), other_vertices.decode_float(from * 12 + 8)).distance_to(
                    Vector3(vertex_data.decode_float(corner * 12), vertex_data.decode_float(corner * 12 + 4), vertex_data.decode_float(corner * 12 + 8)))
                checks.max_position_delta = maxf(checks.max_position_delta, moved)
                # Channels a blend shape cannot carry must already be identical.
                var a := corner * ATTRIBUTE_BYTES
                var b := from * ATTRIBUTE_BYTES
                if attribute_data.decode_u32(a) != other_attributes.decode_u32(b): checks.color_differing += 1
                if attribute_data.decode_u32(a + 4) != other_attributes.decode_u32(b + 4) or attribute_data.decode_u32(a + 8) != other_attributes.decode_u32(b + 8):
                    checks.uv_differing_corners += 1
                    checks.uv_max_delta = maxf(checks.uv_max_delta, maxf(absf(attribute_data.decode_float(a + 4) - other_attributes.decode_float(b + 4)), absf(attribute_data.decode_float(a + 8) - other_attributes.decode_float(b + 8))))
                for word in 4:
                    if attribute_data.decode_u32(a + 12 + word * 4) != other_attributes.decode_u32(b + 12 + word * 4): checks.custom_differing += 1
            blend.append_array(block)
            bounds = bounds.merge(frames[index].get_aabb())
        var entry := source.duplicate()
        entry["blend_shapes"] = blend
        stored.append(entry)
    # A parity group must not differ in any channel a blend shape cannot carry.
    if group.kind == "exact" and (checks.uv_differing_corners > 0 or checks.color_differing > 0 or checks.custom_differing > 0):
        return {"error": "exact group differs in UV/colour/custom data: %s" % JSON.stringify(checks)}
    var mesh := ArrayMesh.new()
    mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
    var names := PackedStringArray()
    for shape in group.shapes: names.append(shape.name)
    mesh.set("_blend_shape_names", names)
    mesh.set("_surfaces", stored)
    if mesh.get_surface_count() != base.get_surface_count() or mesh.get_blend_shape_count() != names.size():
        return {"error": "Godot rejected the assembled blend-shape surfaces"}
    # Blend shapes do not grow the mesh bounds; without this a bent frame can be culled.
    mesh.custom_aabb = bounds
    mesh.set_meta("morph_group", group.id)
    mesh.set_meta("morph_kind", group.kind)
    mesh.set_meta("morph_base_slots", PackedInt32Array(to_ints(group.base.slots)))
    var shape_slots := {}
    for shape in group.shapes:
        shape_slots[shape.name] = PackedInt32Array(to_ints(shape.slots))
    mesh.set_meta("morph_shape_slots", shape_slots)
    var path := "%s/meshes/%s.mesh.tres" % [directory, group.id]
    if Lib.save_resource(mesh, path) != OK: return {"error": "cannot save " + path}
    var inputs := [group.base.mesh]
    var members := PackedStringArray([group.kind, group.base.mesh])
    for shape in group.shapes:
        inputs.append(shape.mesh)
        members.append("%s=%s" % [shape.name, shape.mesh])
    members.append(str(group.signature))
    record(path, "morph-mesh", "\n".join(members).sha256_text().substr(0, 20), inputs)
    var classic_bytes := 0
    for input in inputs:
        classic_bytes += FileAccess.get_file_as_bytes(input).size()
    return {
        "id": group.id, "kind": group.kind, "path": path, "shapes": (group.shapes as Array).size(),
        "vertices": vertex_total, "surfaces": base.get_surface_count(), "checks": checks,
        "bytes": FileAccess.get_file_as_bytes(path).size(), "classic_frame_mesh_bytes": classic_bytes,
        "channels": group.channels,
    }

func to_ints(values: Array) -> Array:
    var out := []
    for value in values: out.append(int(value))
    return out

## channel -> list of {node, group, slots: {slot: shape index or -1}} for each mode.
func group_nodes(rig: Dictionary) -> Dictionary:
    var nodes := {"morph": {}, "smooth": {}, "all": {}}
    for group in rig.groups:
        var node_id: String = group.get("same_as", group.id)
        var slots := {}
        for slot in group.base.slots: slots[int(slot)] = -1
        for index in (group.shapes as Array).size():
            for slot in group.shapes[index].slots: slots[int(slot)] = index
        var shape_names := []
        for shape in group.shapes: shape_names.append(shape.name)
        if group.kind != "exact" and not include_close: continue
        for channel in group.channels:
            var entry := {"node": node_id, "group": group.id, "kind": group.kind, "slots": slots, "shapes": shape_names, "members": slots.size()}
            if group.kind == "exact":
                append_node(nodes.morph, channel, entry)
            append_node(nodes.smooth, channel, entry)
            if not group.has("same_as"):
                if not nodes.all.has(channel): nodes.all[channel] = []
                nodes.all[channel].append(entry)
    return nodes

func append_node(target: Dictionary, channel: String, entry: Dictionary) -> void:
    if not target.has(channel): target[channel] = []
    target[channel].append(entry)

## The group node that represents `slot` on `channel` in this mode, or null.
## Smooth mode prefers the largest group containing the slot, so a run of
## frames stays on one node and can be tweened.
func node_for(nodes: Dictionary, mode: String, channel: String, slot: int) -> Variant:
    if slot < 0 or not nodes[mode].has(channel): return null
    var best: Variant = null
    for entry in nodes[mode][channel]:
        if not entry.slots.has(slot): continue
        if best == null or entry.members > best.members or (entry.members == best.members and entry.kind == "exact"):
            best = entry
    return best

## Source-documented admission of the interval frame -> frame + 1 (the last
## flag is the wrap to frame 0) for one channel's transform, from correlate.py.
func gate(gates: Variant, channel: String, frame: int) -> bool:
    if not (gates is Dictionary) or not gates.has(channel): return false
    var flags: String = gates[channel]
    return frame < flags.length() and flags[frame] == "1"

func build_clip(classic: Animation, rig: Dictionary, nodes: Dictionary, mode: String, signature: PackedStringArray) -> Animation:
    var fps := float(classic.get_meta("source_fps", 0.0))
    var frames := int(classic.get_meta("source_frames", 1))
    var times := Lib.frame_times(frames, fps)
    var looped := classic.loop_mode != Animation.LOOP_NONE
    var tween := mode == "smooth"
    var gates: Variant = rig.tween_gates.get(str(classic.resource_name)) if tween else null
    # Plan per channel: which node (if any) represents each frame.
    var plans := {}
    var covered := 0
    for channel in nodes[mode]:
        var slots := Lib.frame_slots(classic, channel, times)
        var chosen := []
        var any := false
        for frame in frames:
            var entry: Variant = node_for(nodes, mode, channel, slots[frame])
            chosen.append(entry)
            if entry != null:
                any = true
                covered += 1
        if any: plans[channel] = {"slots": slots, "chosen": chosen}
    # A stepped alternate exists only where a group node takes over frames. A
    # tweened alternate also exists for a clip whose part transforms can tween.
    var transform_tweens := 0
    if tween and fps > 0.0 and gates is Dictionary:
        for channel in gates: transform_tweens += (gates[channel] as String).count("1")
    if covered == 0 and transform_tweens == 0: return null
    var animation := classic.duplicate(false) as Animation
    animation.resource_path = ""
    animation.set_meta("morph_mode", mode)
    animation.set_meta("morph_covered_channel_frames", covered)
    var stats := {"mesh_swaps": 0, "mesh_swaps_tweened": 0, "mesh_swaps_stepped_incompatible_geometry": 0, "mesh_swaps_stepped_source_conditions": 0}
    for channel in nodes.all:
        var plan: Variant = plans.get(channel)
        # Every group node of the rig is keyed in every alternate clip, so a node
        # left visible by the previous clip cannot linger.
        for entry in nodes.all[channel]:
            var node_path := "Channels/channel_%s/%s" % [channel, entry.node]
            var visible := []
            var used := false
            for frame in frames:
                var shown: bool = plan != null and plan.chosen[frame] != null and plan.chosen[frame].node == entry.node
                visible.append(shown)
                used = used or shown
            step_track(animation, node_path + ":visible", times, visible)
            if not used: continue
            signature.append("%s %s" % [animation.resource_name, node_path])
            # Source opacity on the frames this node covers (255 opaque); stepped in every mode.
            var opacity := Lib.frame_values(classic, "Channels/channel_%s:active_opacity" % channel, times, 255)
            var transparency := []
            var translucent := false
            for frame in frames:
                var value := 1.0 - float(int(opacity[frame])) / 255.0 if visible[frame] else 0.0
                transparency.append(value)
                translucent = translucent or value != 0.0
            if translucent: step_track(animation, node_path + ":transparency", times, transparency)
            # A mesh interval tweens only between two frames of the SAME group
            # node (compatible geometry) and only where the source conditions
            # admit the channel's transform as well; otherwise it stays stepped.
            var tweens := []
            for frame in frames:
                var chosen: Variant = plan.chosen[frame]
                var next_chosen: Variant = plan.chosen[(frame + 1) % frames]
                var same_node: bool = chosen != null and next_chosen != null and chosen.node == entry.node and next_chosen.node == entry.node
                tweens.append(tween and same_node and gate(gates, channel, frame) and (frame + 1 < frames or looped))
            for shape in (entry.shapes as Array).size():
                var weights := []
                for frame in frames:
                    var chosen: Variant = plan.chosen[frame]
                    var on: bool = chosen != null and chosen.node == entry.node and int(chosen.slots[plan.slots[frame]]) == shape
                    weights.append(1.0 if on else 0.0)
                var path := "%s:%s" % [node_path, entry.shapes[shape]]
                var track := animation.add_track(Animation.TYPE_BLEND_SHAPE)
                animation.track_set_path(track, NodePath(path))
                if tween:
                    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
                    var keys := linear_keys(times, weights, tweens)
                    for key in keys.keys:
                        var index := animation.blend_shape_track_insert_key(track, key[0], key[1])
                        animation.track_set_key_transition(track, index, key[2])
                    animation.track_set_interpolation_loop_wrap(track, keys.wrap)
                else:
                    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
                    animation.track_set_interpolation_loop_wrap(track, false)
                    for frame in frames:
                        if frame == 0 or weights[frame] != weights[frame - 1]:
                            animation.blend_shape_track_insert_key(track, times[frame], weights[frame])
        if plan == null: continue
        # The classic anchor is hidden on exactly the frames a group node shows.
        var part_track := animation.find_track(NodePath("Channels/channel_%s:active_part" % channel), Animation.TYPE_VALUE)
        var parts := []
        for frame in frames:
            var slot: int = plan.slots[frame]
            parts.append(StringName("") if plan.chosen[frame] != null or slot < 0 else StringName("part_%d" % slot))
        while animation.track_get_key_count(part_track) > 0:
            animation.track_remove_key(part_track, 0)
        for frame in frames:
            if frame == 0 or parts[frame] != parts[frame - 1]:
                animation.track_insert_key(part_track, times[frame], parts[frame])
    if tween:
        # What the tweened clip does with every frame-to-frame mesh change of the
        # rig's multi-mesh channels, so a stepped fallback is never called tweened.
        for channel in rig.channels:
            var slots := Lib.frame_slots(classic, channel, times)
            var plan: Variant = plans.get(channel)
            for frame in frames:
                var next := (frame + 1) % frames
                if frame + 1 == frames and not looped: continue
                if slots[frame] < 0 or slots[next] < 0 or slots[frame] == slots[next]: continue
                stats.mesh_swaps += 1
                var a: Variant = plan.chosen[frame] if plan != null else null
                var b: Variant = plan.chosen[next] if plan != null else null
                if a == null or b == null or a.node != b.node:
                    stats.mesh_swaps_stepped_incompatible_geometry += 1
                elif not gate(gates, channel, frame):
                    stats.mesh_swaps_stepped_source_conditions += 1
                else:
                    stats.mesh_swaps_tweened += 1
        var transforms := tween_transforms(animation, times, frames, looped, gates)
        for name in stats: animation.set_meta("tween_" + name, stats[name])
        for name in transforms: animation.set_meta("tween_" + name, transforms[name])
    return animation

## A stepped native value track from per-frame values (key only on change).
func step_track(animation: Animation, path: String, times: PackedFloat64Array, values: Array) -> void:
    var track := animation.add_track(Animation.TYPE_VALUE)
    animation.track_set_path(track, NodePath(path))
    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
    animation.track_set_interpolation_loop_wrap(track, false)
    animation.value_track_set_update_mode(track, Animation.UPDATE_DISCRETE)
    for frame in values.size():
        if frame == 0 or values[frame] != values[frame - 1]:
            animation.track_insert_key(track, times[frame], values[frame])

## Keys for a linearly interpolated track that is exactly each frame's value at
## the frame's own time, tweens across the admitted intervals and holds across
## the others. A held interval is a key with transition 0, which Godot keeps
## constant until the next key (measured in engine_facts.gd); no extra keys and
## no time offsets are involved. `tweens[f]` is the interval f -> f + 1; the last
## entry is the wrap to frame 0. Each key is [time, value, transition].
func linear_keys(times: PackedFloat64Array, values: Array, tweens: Array) -> Dictionary:
    var keys := []
    var count := values.size()
    var wraps: bool = count > 1 and bool(tweens[count - 1]) and values[0] != values[count - 1]
    for frame in count:
        var previous_same: bool = frame > 0 and values[frame - 1] == values[frame]
        var next_same: bool = (values[frame + 1] == values[frame]) if frame + 1 < count else not wraps
        if frame == 0 or not (previous_same and next_same):
            keys.append([times[frame], values[frame], 1.0 if tweens[frame] else 0.0])
    return {"keys": keys, "wrap": wraps}

## Opt-in tweening of channel transforms, on the intervals the source's own
## (dormant) interpolation conditions admit and nowhere else.
##
## A Transform3D key is replaced by four Vector3 keys (basis columns and
## origin). Component-wise interpolation keeps every source key exact, including
## sheared and stretched bases, where Godot's Transform3D interpolation
## decomposes the basis and alters the key itself (measured in engine_facts.gd).
## It is NOT the original interpolator, which blends a sample's local
## quaternion, scale diagonal and translation before the hierarchy is composed.
func tween_transforms(animation: Animation, times: PackedFloat64Array, frames: int, looped: bool, gates: Variant) -> Dictionary:
    var result := {"transform_intervals_tweened": 0, "transform_changes_held": 0, "transform_channels_tweened": 0}
    var targets := []
    for track in animation.get_track_count():
        if animation.track_get_type(track) != Animation.TYPE_VALUE: continue
        var path := str(animation.track_get_path(track))
        if not (path.begins_with("Channels/channel_") and path.ends_with(":transform") and path.count("/") == 1): continue
        var channel := path.get_slice(":", 0).trim_prefix("Channels/channel_")
        var values := []
        for time in times:
            values.append(animation.value_track_interpolate(track, time))
        var tweens := []
        var any := false
        for frame in frames:
            var changes: bool = values[frame] != values[(frame + 1) % frames]
            var ok := gate(gates, channel, frame) and (frame + 1 < frames or looped)
            tweens.append(ok)
            if changes and (frame + 1 < frames or looped):
                if ok:
                    result.transform_intervals_tweened += 1
                    any = true
                else:
                    result.transform_changes_held += 1
        # A channel with nothing to tween keeps its classic stepped track untouched.
        if any: targets.append([track, path, values, tweens])
    targets.reverse()
    for item in targets: animation.remove_track(item[0])
    for item in targets:
        var path: String = item[1]
        var values: Array = item[2]
        var tweens: Array = item[3]
        result.transform_channels_tweened += 1
        for part in ["basis:x", "basis:y", "basis:z", "origin"]:
            var components := []
            for value in values:
                var transform: Transform3D = value
                match part:
                    "basis:x": components.append(transform.basis.x)
                    "basis:y": components.append(transform.basis.y)
                    "basis:z": components.append(transform.basis.z)
                    _: components.append(transform.origin)
            var track := animation.add_track(Animation.TYPE_VALUE)
            animation.track_set_path(track, NodePath("%s:%s" % [path, part]))
            animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
            animation.value_track_set_update_mode(track, Animation.UPDATE_CONTINUOUS)
            var keys := linear_keys(times, components, tweens)
            for key in keys.keys: animation.track_insert_key(track, key[0], key[1], key[2])
            animation.track_set_interpolation_loop_wrap(track, keys.wrap)
    return result

## An inherited scene of the accepted actor scene: the classic nodes and the
## classic default library stay as they are; group nodes and the alternate
## libraries are the only additions.
func write_actor_scene(actor_path: String, directory: String, rig: Dictionary, nodes: Dictionary, mesh_paths: Dictionary, library_paths: Dictionary) -> Dictionary:
    var classic := load(actor_path) as PackedScene
    if classic == null: return {"error": "cannot load " + actor_path}
    var actor := classic.instantiate() as Node3D
    var root_name := str(actor.name)
    var lines := PackedStringArray()
    var externals := PackedStringArray()
    # Like the converter's own text output, references are by path only.
    externals.append("[ext_resource type=\"PackedScene\" path=\"%s\" id=\"classic\"]" % actor_path)
    var mesh_ids := {}
    var body := PackedStringArray()
    body.append("[node name=\"%s\" instance=ExtResource(\"classic\")]\n" % root_name)
    var added := []
    var inputs := [actor_path]
    var channels: Array = nodes.all.keys()
    channels.sort_custom(func(a, b): return int(a) < int(b))
    for channel in channels:
        var channel_node := actor.get_node_or_null("Channels/channel_%s" % channel)
        if channel_node == null:
            actor.free()
            return {"error": "%s has no channel_%s" % [actor_path, channel]}
        for entry in nodes.all[channel]:
            var group: Dictionary = entry_group(rig, entry.group)
            var base_slot := int(group.base.slots[0])
            var visual := channel_node.get_node_or_null("part_%d/payload_%d/Visual" % [base_slot, base_slot]) as MeshInstance3D
            if visual == null:
                actor.free()
                return {"error": "%s channel_%s has no classic visual for slot %d" % [actor_path, channel, base_slot]}
            # Channel-relative placement of the frame mesh (anchor * payload * visual).
            var local := Transform3D.IDENTITY
            var walk: Node3D = visual
            while walk != channel_node:
                local = walk.transform * local
                walk = walk.get_parent() as Node3D
            var mesh_path: String = mesh_paths[entry.group]
            if not mesh_ids.has(mesh_path):
                mesh_ids[mesh_path] = "mesh_%d" % (mesh_ids.size() + 1)
                externals.append("[ext_resource type=\"ArrayMesh\" path=\"%s\" id=\"%s\"]" % [mesh_path, mesh_ids[mesh_path]])
                inputs.append(mesh_path)
            var text := "[node name=\"%s\" type=\"MeshInstance3D\" parent=\"Channels/channel_%s\"]\n" % [entry.node, channel]
            if local != Transform3D.IDENTITY: text += "transform = %s\n" % var_to_str(local)
            text += "visible = false\n"
            text += "layers = %d\n" % visual.layers
            if visual.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON: text += "cast_shadow = %d\n" % visual.cast_shadow
            text += "mesh = ExtResource(\"%s\")\n" % mesh_ids[mesh_path]
            text += "metadata/morph_group = \"%s\"\n" % entry.group
            body.append(text)
            added.append("Channels/channel_%s/%s" % [channel, entry.node])
    actor.free()
    var player := "[node name=\"AnimationPlayer\" parent=\".\"]\n"
    var modes: Array = library_paths.keys()
    modes.sort()
    for mode in modes:
        externals.append("[ext_resource type=\"AnimationLibrary\" path=\"%s\" id=\"library_%s\"]" % [library_paths[mode], mode])
        player += "libraries/%s = ExtResource(\"library_%s\")\n" % [mode, mode]
        inputs.append(library_paths[mode])
    body.append(player)
    var path := "%s/actors/%s" % [directory, actor_path.get_file()]
    Lib.ensure_directory(path)
    var uid := ResourceUID.id_to_text(Lib.register_uid(path))
    lines.append("[gd_scene load_steps=%d format=3 uid=\"%s\"]\n" % [externals.size() + 1, uid])
    lines.append("\n".join(externals) + "\n")
    lines.append("\n".join(body))
    var file := FileAccess.open(path, FileAccess.WRITE)
    file.store_string("\n".join(lines))
    file.close()
    # The text is only accepted once Godot loads it as the intended scene.
    var check := validate_actor_scene(path, added, modes)
    if not check.is_empty(): return {"error": "%s: %s" % [path, check]}
    record(path, "actor-scene", ("\n".join(PackedStringArray(added)) + actor_path).sha256_text().substr(0, 20), inputs)
    return {"classic": actor_path, "path": path, "nodes": added.size()}

func validate_actor_scene(path: String, added: Array, modes: Array) -> String:
    var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
    if scene == null: return "Godot cannot load the inherited scene"
    if scene.get_state().get_base_scene_state() == null: return "scene is not an inherited scene"
    var actor := scene.instantiate() as Node3D
    var problem := ""
    for node_path in added:
        var node := actor.get_node_or_null(node_path) as MeshInstance3D
        if node == null or node.mesh == null or (node.mesh as ArrayMesh).get_blend_shape_count() == 0:
            problem = "missing group node " + node_path
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    if not player.has_animation_library(&""): problem = "classic default library lost"
    for mode in modes:
        if not player.has_animation_library(StringName(mode)): problem = "library %s not attached" % mode
    actor.free()
    return problem

func entry_group(rig: Dictionary, id: String) -> Dictionary:
    for group in rig.groups:
        if group.id == id: return group
    return {}

func uid_text_of(path: String) -> String:
    var id := ResourceLoader.get_resource_uid(path)
    return ResourceUID.id_to_text(id) if id != ResourceUID.INVALID_ID else ""
