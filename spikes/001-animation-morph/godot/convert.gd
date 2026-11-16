extends SceneTree
## Offline generation of the OPTIONAL morph alternates from accepted assets.
##
## Reads the correlation plan (original-index proof, tools/correlate.py) and the
## accepted classic resources; writes generator-owned native resources under
## res://modern/animation-morph/ only:
##   meshes/exact_<slot>.mesh.tres   one ArrayMesh for a group of mutually exact
##                                   frame meshes, a blend shape per further frame
##   meshes/tween_<slot>.mesh.tres   one frame mesh, unchanged, with a blend shape
##                                   `to_<slot>` per compatible frame that follows it
##   morph.animations.res            stepped alternate clips (same poses, same timing)
##   smooth.animations.res           tweened alternate clips (opt-in modernization)
##   actors/<Actor>.tscn             inherited scene of the classic actor scene
## The classic output is never written. User-owned overrides are never written.
##
##   godot --headless --path <preview> --script res://spike/convert.gd -- \
##       --rig <key> [--rig <key>] | --all  [--modes morph,smooth] [--tag <text>]

const Lib := preload("res://spike/morph_lib.gd")
const TWEEN_PARTS := "res://spike/tween_parts.gd"

var manifest := {}
var summary := {"rigs": [], "meshes": 0, "clips_morph": 0, "clips_smooth": 0}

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
        i += 1
    var started := Time.get_ticks_msec()
    var correlation: Dictionary = Lib.read_json(correlation_path)
    var previous: Variant = Lib.read_json(Lib.OUT_ROOT + "/manifest.json") if FileAccess.file_exists(Lib.OUT_ROOT + "/manifest.json") else null
    manifest = {
        "generator": Lib.GENERATOR,
        "generator_version": Lib.GENERATOR_VERSION,
        "godot": Engine.get_version_info().string,
        "tag": tag,
        "options": {"modes": modes, "dropped": correlation.dropped, "transform_policy": correlation.transform_policy},
        "correlation_rule": correlation.rule,
        "assets": {},
    }
    for rig in correlation.rigs:
        if (rig.groups as Array).is_empty() and (rig.get("transitions", []) as Array).is_empty(): continue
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
    var result := {"key": rig.key, "family": rig.family, "level": rig.level, "directory": directory, "groups": [], "transitions": [], "actors": []}
    var tweening := modes.has("smooth")

    # 1. Morph meshes.
    var mesh_paths := {}
    for group in rig.groups:
        var built := build_mesh(group, directory)
        if built.has("error"): return {"error": "%s: %s" % [group.id, built.error]}
        mesh_paths[group.id] = built.path
        result.groups.append(built)
        summary.meshes += 1
    if tweening:
        for transition in rig.get("transitions", []):
            var built := build_mesh(transition, directory)
            if built.has("error"): return {"error": "%s: %s" % [transition.id, built.error]}
            mesh_paths[transition.id] = built.path
            result.transitions.append(built)
            summary.meshes += 1

    # 2. Alternate clips.
    var library := load(library_path) as AnimationLibrary
    if library == null: return {"error": "cannot load " + library_path}
    var nodes := plan_nodes(rig, tweening)
    var libraries := {}
    for mode in modes:
        libraries[mode] = AnimationLibrary.new()
    var clip_stats := {"classic_clips": 0, "morph": 0, "smooth": 0, "classic_tracks": 0, "morph_tracks": 0, "smooth_tracks": 0,
        "mesh_changes": 0, "mesh_changes_tweened": 0, "mesh_changes_stepped": 0, "tweened_by_class": {}, "stepped_by_reason": {},
        "transform_intervals_tweened": 0, "transform_changes_held": 0}
    var names := library.get_animation_list()
    names.sort()
    var signature_lines := {"morph": PackedStringArray(), "smooth": PackedStringArray()}
    for name in names:
        var classic := library.get_animation(name)
        clip_stats.classic_clips += 1
        clip_stats.classic_tracks += classic.get_track_count()
        if modes.has("morph"):
            var stepped := build_morph_clip(classic, nodes, signature_lines.morph)
            if stepped != null:
                (libraries.morph as AnimationLibrary).add_animation(name, stepped)
                clip_stats.morph += 1
                clip_stats.morph_tracks += stepped.get_track_count()
        if tweening:
            var tweened := build_tween_clip(classic, rig, nodes, signature_lines.smooth)
            if tweened != null:
                (libraries.smooth as AnimationLibrary).add_animation(name, tweened)
                clip_stats.smooth += 1
                clip_stats.smooth_tracks += tweened.get_track_count()
                for field in ["mesh_changes", "mesh_changes_tweened", "mesh_changes_stepped", "transform_intervals_tweened", "transform_changes_held"]:
                    clip_stats[field] += int(tweened.get_meta("tween_" + field, 0))
                for field in ["tweened_by_class", "stepped_by_reason"]:
                    var counts: Dictionary = tweened.get_meta("tween_" + field, {})
                    for item in counts: clip_stats[field][item] = int(clip_stats[field].get(item, 0)) + int(counts[item])
    var library_paths := {}
    for mode in modes:
        var path := "%s/%s.animations.res" % [directory, mode]
        if (libraries[mode] as AnimationLibrary).get_animation_list().is_empty(): continue
        if Lib.save_resource(libraries[mode], path, ResourceSaver.FLAG_COMPRESS) != OK:
            return {"error": "cannot save " + path}
        library_paths[mode] = path
        record(path, "animation-library", "\n".join(signature_lines[mode]).sha256_text().substr(0, 20), [library_path])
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

## ArrayMesh with one frame mesh as the surface data and further frame meshes
## as blend shapes. NORMALIZED mode with absolute shape data: at one shape's
## weight 1 the GPU evaluates 0 * base + 1 * shape, the frame's own points.
##
## Surfaces are assembled from the accepted meshes' STORED buffers, not from
## decoded arrays: Godot packs normals/tangents into 16-bit octahedral pairs, and
## decoding then re-encoding them moves some by one step. Copying the stored
## 12-byte position and 8-byte normal/tangent records keeps base and shapes
## bit-identical to the frame meshes they come from.
##
## kind "exact": the frames are shapes of ONE mesh; UV, colour and custom data
##   must be byte-identical, or the build fails.
## kind "tween": the base is frame mesh a itself and stays what is shown at a
##   source frame; a shape only says where a's points go next, so the following
##   frame's UVs and triangles are not needed and are not required to match.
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
                # Channels a blend shape cannot carry.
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
    # Frames that share ONE mesh must not differ in any channel a blend shape cannot carry.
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
    var shape_classes := {}
    for shape in group.shapes:
        shape_slots[shape.name] = PackedInt32Array(to_ints(shape.slots))
        shape_classes[shape.name] = shape.get("class", "exact")
    mesh.set_meta("morph_shape_slots", shape_slots)
    if group.kind == "tween": mesh.set_meta("morph_shape_classes", shape_classes)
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

## What the alternates add to the actor.
##   exact[channel]  = [{node, group, slots: {slot: shape index or -1}, shapes: [names]}]
##   tween[channel]  = {slot: {node, group, targets: {slot: shape index}, shapes: [names]}}
func plan_nodes(rig: Dictionary, tweening: bool) -> Dictionary:
    var nodes := {"exact": {}, "tween": {}}
    for group in rig.groups:
        var slots := {}
        for slot in group.base.slots: slots[int(slot)] = -1
        for index in (group.shapes as Array).size():
            for slot in group.shapes[index].slots: slots[int(slot)] = index
        var shape_names := []
        for shape in group.shapes: shape_names.append(shape.name)
        for channel in group.channels:
            if not nodes.exact.has(channel): nodes.exact[channel] = []
            nodes.exact[channel].append({"node": str(group.id), "group": str(group.id), "slots": slots, "shapes": shape_names})
    if tweening:
        for transition in rig.get("transitions", []):
            var targets := {}
            for index in (transition.shapes as Array).size():
                for slot in transition.shapes[index].slots: targets[int(slot)] = index
            var shape_names := []
            for shape in transition.shapes: shape_names.append(shape.name)
            for channel in transition.channels:
                if not nodes.tween.has(channel): nodes.tween[channel] = {}
                for slot in transition.base.slots:
                    nodes.tween[channel][int(slot)] = {"node": str(transition.id), "group": str(transition.id), "targets": targets, "shapes": shape_names, "base_slot": int(transition.base.slots[0])}
    return nodes

## Source-documented admission of the interval frame -> frame + 1 (the last
## flag is the wrap to frame 0) for one channel's transform, from correlate.py.
func gate(gates: Variant, channel: String, frame: int) -> bool:
    return gate_code(gates, channel, frame) == "1"

func gate_code(gates: Variant, channel: String, frame: int) -> String:
    if not (gates is Dictionary) or not gates.has(channel): return "absent"
    var flags: String = gates[channel]
    return flags[frame] if frame < flags.length() else "absent"

## Stepped alternate of one clip: on the frames an exact group covers, the
## group node shows the frame through one-hot blend weights with stepped keys.
## Same poses at the same times; nothing else in the clip changes.
func build_morph_clip(classic: Animation, nodes: Dictionary, signature: PackedStringArray) -> Animation:
    var fps := float(classic.get_meta("source_fps", 0.0))
    var frames := int(classic.get_meta("source_frames", 1))
    var times := Lib.frame_times(frames, fps)
    var plans := {}
    var covered := 0
    for channel in nodes.exact:
        var slots := Lib.frame_slots(classic, channel, times)
        var chosen := []
        var any := false
        for frame in frames:
            var entry: Variant = null
            for candidate in nodes.exact[channel]:
                if candidate.slots.has(slots[frame]): entry = candidate
            chosen.append(entry)
            if entry != null:
                any = true
                covered += 1
        if any: plans[channel] = {"slots": slots, "chosen": chosen}
    if covered == 0: return null
    var animation := classic.duplicate(false) as Animation
    animation.resource_path = ""
    animation.set_meta("morph_mode", "morph")
    animation.set_meta("morph_covered_channel_frames", covered)
    for channel in nodes.exact:
        var plan: Variant = plans.get(channel)
        # Every group node is keyed in every alternate clip, so a node left
        # visible by the previous clip cannot linger.
        for entry in nodes.exact[channel]:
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
            # Source opacity on the frames this node covers (255 opaque).
            var opacity := Lib.frame_values(classic, "Channels/channel_%s:active_opacity" % channel, times, 255)
            var transparency := []
            var translucent := false
            for frame in frames:
                var value := 1.0 - float(int(opacity[frame])) / 255.0 if visible[frame] else 0.0
                transparency.append(value)
                translucent = translucent or value != 0.0
            if translucent: step_track(animation, node_path + ":transparency", times, transparency)
            for shape in (entry.shapes as Array).size():
                var track := animation.add_track(Animation.TYPE_BLEND_SHAPE)
                animation.track_set_path(track, NodePath("%s:%s" % [node_path, entry.shapes[shape]]))
                animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
                animation.track_set_interpolation_loop_wrap(track, false)
                var previous := -1.0
                for frame in frames:
                    var chosen: Variant = plan.chosen[frame]
                    var weight := 1.0 if chosen != null and chosen.node == entry.node and int(chosen.slots[plan.slots[frame]]) == shape else 0.0
                    if frame == 0 or weight != previous:
                        animation.blend_shape_track_insert_key(track, times[frame], weight)
                    previous = weight
        if plan == null: continue
        var parts := []
        for frame in frames:
            var slot: int = plan.slots[frame]
            parts.append(StringName("") if plan.chosen[frame] != null or slot < 0 else StringName("part_%d" % slot))
        rekey_active_part(animation, channel, times, parts)
    # The tween alternate's nodes stay hidden in a stepped clip.
    for channel in nodes.tween:
        step_track(animation, "Channels/channel_%s/Tween:shown" % channel, times, [StringName("")])
    return animation

## Tweened alternate of one clip (opt-in).
##
## A channel frame whose mesh has a transition mesh is shown by that mesh's
## node at weight 0: the unmodified frame mesh. Where the next source frame is
## a compatible frame mesh and the channel's transform interval is admitted,
## the shape `to_<next>` runs from 0 to 1 over the interval, and at the next
## frame's time that frame's own mesh takes over. Every other mesh change stays
## stepped and is counted with its reason in the clip's metadata.
func build_tween_clip(classic: Animation, rig: Dictionary, nodes: Dictionary, signature: PackedStringArray) -> Animation:
    var fps := float(classic.get_meta("source_fps", 0.0))
    var frames := int(classic.get_meta("source_frames", 1))
    var times := Lib.frame_times(frames, fps)
    var looped := classic.loop_mode != Animation.LOOP_NONE
    var gates: Variant = rig.tween_gates.get(str(classic.resource_name))
    # Every channel that shows parts, and what each frame shows.
    var channels := {}
    for track in classic.get_track_count():
        var path := str(classic.track_get_path(track))
        if path.begins_with("Channels/channel_") and path.ends_with(":active_part"):
            var channel := path.get_slice(":", 0).trim_prefix("Channels/channel_")
            channels[channel] = Lib.frame_slots(classic, channel, times)
    var stats := {"mesh_changes": 0, "mesh_changes_tweened": 0, "mesh_changes_stepped": 0}
    var parent_runs: Variant = rig.get("tween_parents", {}).get(str(classic.resource_name))
    var rebase := rebase_plan(classic, rig, times, frames, looped, gates, parent_runs)
    var tweened_by_class := {}
    var stepped_by_reason := {}
    var mesh_tweens := {}     # channel -> per frame: shape index tweened over the interval, or -1
    var node_frames := 0
    for channel in channels:
        var slots: PackedInt32Array = channels[channel]
        var tweens := []
        for frame in frames:
            var next := (frame + 1) % frames
            var shape := -1
            var a := slots[frame]
            var b := slots[next]
            var entry: Variant = nodes.tween.get(channel, {}).get(a)
            if entry != null: node_frames += 1
            if a != b and a >= 0 and b >= 0 and (frame + 1 < frames or looped):
                var pair_class := str(rig.pair_classes.get("%d>%d" % [a, b], "unknown"))
                stats.mesh_changes += 1
                if rebase.ends.get(channel, {}).has(frame):
                    stats.mesh_changes_stepped += 1
                    stepped_by_reason["re-based (set motion)"] = int(stepped_by_reason.get("re-based (set motion)", 0)) + 1
                elif entry != null and entry.targets.has(b) and gate(gates, channel, frame):
                    shape = int(entry.targets[b])
                    stats.mesh_changes_tweened += 1
                    tweened_by_class[pair_class] = int(tweened_by_class.get(pair_class, 0)) + 1
                else:
                    var reason := pair_class
                    if ["exact", "uv_step", "flip_step"].has(pair_class): reason = "transform interval not admitted (%s)" % gate_code(gates, channel, frame)
                    stats.mesh_changes_stepped += 1
                    stepped_by_reason[reason] = int(stepped_by_reason.get(reason, 0)) + 1
            tweens.append(shape)
        mesh_tweens[channel] = tweens
    var transform_tweens := 0
    if fps > 0.0 and gates is Dictionary:
        for channel in gates: transform_tweens += (gates[channel] as String).count("1")
    if node_frames == 0 and transform_tweens == 0: return null
    var animation := classic.duplicate(false) as Animation
    animation.resource_path = ""
    animation.set_meta("morph_mode", "smooth")
    for channel in nodes.tween:
        var container := "Channels/channel_%s/Tween" % channel
        if not channels.has(channel):
            step_track(animation, container + ":shown", times, [StringName("")])
            continue
        var slots: PackedInt32Array = channels[channel]
        var shown := []
        var parts := []
        var used := {}
        for frame in frames:
            var slot := slots[frame]
            var entry: Variant = nodes.tween[channel].get(slot)
            shown.append(StringName(entry.node) if entry != null else StringName(""))
            parts.append(StringName("") if entry != null or slot < 0 else StringName("part_%d" % slot))
            if entry != null: used[entry.node] = entry
        step_track(animation, container + ":shown", times, shown)
        if used.is_empty(): continue
        rekey_active_part(animation, channel, times, parts)
        # Source opacity (255 opaque) reaches the shown node through the container.
        var opacity := Lib.frame_values(classic, "Channels/channel_%s:active_opacity" % channel, times, 255)
        var translucent := false
        var values := []
        for frame in frames:
            var value := int(opacity[frame]) if shown[frame] != StringName("") else 255
            values.append(value)
            translucent = translucent or value != 255
        if translucent: step_track(animation, container + ":opacity", times, values)
        var tweens: Array = mesh_tweens[channel]
        var node_names: Array = used.keys()
        node_names.sort()
        for node_name in node_names:
            var entry: Dictionary = used[node_name]
            signature.append("%s %s/%s" % [animation.resource_name, container, node_name])
            # Every shape of a shown node is keyed, so a weight left by an earlier clip cannot linger.
            for shape in (entry.shapes as Array).size():
                var weights := []
                var ramps := []
                for frame in frames:
                    var here: bool = shown[frame] == StringName(node_name)
                    var previous := posmod(frame - 1, frames)
                    var arrived: bool = (frame > 0 or looped) and shown[previous] == StringName(node_name) and int(tweens[previous]) == shape
                    weights.append(1.0 if arrived and not here else 0.0)
                    ramps.append(here and int(tweens[frame]) == shape)
                var track := animation.add_track(Animation.TYPE_BLEND_SHAPE)
                animation.track_set_path(track, NodePath("%s/%s:%s" % [container, node_name, entry.shapes[shape]]))
                animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
                var keys := linear_keys(times, weights, ramps)
                for key in keys.keys:
                    var index := animation.blend_shape_track_insert_key(track, key[0], key[1])
                    animation.track_set_key_transition(track, index, key[2])
                animation.track_set_interpolation_loop_wrap(track, keys.wrap)
    # The stepped alternate's group nodes stay hidden in a tweened clip.
    for channel in nodes.exact:
        for entry in nodes.exact[channel]:
            step_track(animation, "Channels/channel_%s/%s:visible" % [channel, entry.node], times, [false])
    var transforms := tween_transforms(animation, times, frames, looped, gates, parent_runs, rebase.ends, rebase.carriers, rebase.decals)
    if not rebase.ends.is_empty(): animation.set_meta("tween_rebased", rebase.ends)
    if not rebase.carriers.is_empty(): animation.set_meta("tween_carriers", rebase.carriers)
    for name in stats: animation.set_meta("tween_" + name, stats[name])
    animation.set_meta("tween_tweened_by_class", tweened_by_class)
    animation.set_meta("tween_stepped_by_reason", stepped_by_reason)
    for name in transforms: animation.set_meta("tween_" + name, transforms[name])
    return animation

## The classic anchor is hidden on exactly the frames an alternate node shows.
func rekey_active_part(animation: Animation, channel: String, times: PackedFloat64Array, parts: Array) -> void:
    var track := animation.find_track(NodePath("Channels/channel_%s:active_part" % channel), Animation.TYPE_VALUE)
    if track < 0: return
    while animation.track_get_key_count(track) > 0:
        animation.track_remove_key(track, 0)
    for frame in parts.size():
        if frame == 0 or parts[frame] != parts[frame - 1]:
            animation.track_insert_key(track, times[frame], parts[frame])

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

## Opt-in tweening of channel transforms, on the intervals the plan's gates
## admit (by default the source's own dormant-interpolation conditions) and
## nowhere else.
##
## Each admitted interval follows what the original's (dormant) interpolator
## does: the pose RELATIVE TO THE SOURCE PARENT (the frame's hierarchy table,
## `tween_parents` in the plan) is blended as rotation (slerp), stretch/shear
## (component-wise) and translation (linear), then composed through the
## parent's own interpolated pose. A channel whose parent is held or absent is
## blended the same way on its composed pose. So a part turns rigidly instead
## of shrinking through the chord of a large rotation, and stays attached at
## its joint.
##
## Native Godot tracks keep it: a Transform3D key is replaced by four Vector3
## keys (basis columns and origin), because Godot's Transform3D interpolation
## decomposes the basis and alters sheared keys (measured in engine_facts.gd).
## Every source key is kept exactly; where the curve bends more than the
## tolerance below, sub-keys sampled from it are added inside the interval
## (1, 2, 4, 8 or 16 linear segments, the fewest that stay within tolerance).
const CURVE_SAMPLES := 16
const CURVE_BASIS_TOLERANCE := 0.005    # basis column deviation, relative to its length
const CURVE_ORIGIN_TOLERANCE := 0.002   # origin deviation in metres

func tween_transforms(animation: Animation, times: PackedFloat64Array, frames: int, looped: bool, gates: Variant, parent_runs: Variant, ends: Dictionary = {}, carriers: Dictionary = {}, decals: Dictionary = {}) -> Dictionary:
    var result := {"transform_intervals_tweened": 0, "transform_changes_held": 0, "transform_channels_tweened": 0, "transform_held_by_reason": {},
        "transform_intervals_curved": 0, "transform_subkeys": 0, "transform_intervals_relative_to_parent": 0, "transform_intervals_mirror_fallback": 0,
        "transform_intervals_rebased": 0, "transform_intervals_carried": 0}
    var reasons := {"k": "channel has no geometry there (not an object sample)", "w": "loop wrap of a state that does not loop to itself",
        "h": "next frame uses another hierarchy table", "c": "channel sits in another column of the next frame",
        "a": "channel has no sample in the next frame", "m": "sample has no matrix", "s": "single-frame clip", "absent": "channel not in the source clip"}
    var context := {"values": {}, "tweens": {}, "parents": {}, "frames": frames, "cache": {}, "mirror": 0, "ends": ends, "carriers": carriers, "decals": decals}
    var tracks := {}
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
                    var reason: String = reasons.get(gate_code(gates, channel, frame), "not admitted")
                    result.transform_held_by_reason[reason] = int(result.transform_held_by_reason.get(reason, 0)) + 1
        context.values[channel] = values
        context.tweens[channel] = tweens
        # A channel with nothing to tween keeps its classic stepped track untouched.
        if any: tracks[channel] = [track, path]
    if parent_runs is Dictionary:
        for channel in parent_runs:
            var parents := PackedStringArray()
            for run in parent_runs[channel]:
                for count in int(run[1]): parents.append(str(run[0]))
            if parents.size() == frames: context.parents[channel] = parents
    var order: Array = tracks.keys()
    order.sort_custom(func(a, b): return tracks[a][0] > tracks[b][0])
    for channel in order: animation.remove_track(tracks[channel][0])
    order.reverse()
    # Straight segments per curved interval: the fewest within tolerance, and
    # at least as many as any child carried relative to this channel there, so
    # parent and child share sub-key times and the joint stays attached.
    var segments := {}
    for channel in order:
        var values: Array = context.values[channel]
        var tweens: Array = context.tweens[channel]
        var per_frame := []
        for frame in frames:
            var next := (frame + 1) % frames
            var count := 1
            if tweens[frame] and end_pose(context, channel, frame) != values[frame]:
                if context.decals.get(channel, {}).has(frame): result.transform_intervals_carried += 1
                elif relative_parent(context, channel, frame) != "": result.transform_intervals_relative_to_parent += 1
                var curve := []
                for sample in CURVE_SAMPLES + 1:
                    curve.append(pose_at(context, channel, frame, float(sample) / CURVE_SAMPLES))
                while count < CURVE_SAMPLES and not within_tolerance(curve, count): count *= 2
                if context.decals.get(channel, {}).has(frame): count = maxi(count, DECAL_SEGMENTS)
            per_frame.append(count)
        segments[channel] = per_frame
    for channel in order:
        for frame in frames:
            var child: String = channel
            var parent := relative_parent(context, child, frame)
            while parent != "" and segments.has(parent):
                segments[parent][frame] = maxi(segments[parent][frame], segments[channel][frame])
                child = parent
                parent = relative_parent(context, child, frame)
    for channel in order:
        var path: String = tracks[channel][1]
        var values: Array = context.values[channel]
        var tweens: Array = context.tweens[channel]
        result.transform_channels_tweened += 1
        # Sub-keys of every curved interval, shared by the four component tracks,
        # plus that interval's two source keys (one component may not change
        # over it, so its own keys may have been merged away).
        var extra := {}
        var held_ends := {}    # re-based ends: held (transition 0) until the source key
        var bounds := {}
        var curved_wrap := false
        for frame in frames:
            var next := (frame + 1) % frames
            var count: int = segments[channel][frame]
            var rebased: bool = tweens[frame] and context.ends.get(channel, {}).has(frame)
            if not rebased and (count == 1 or values[frame] == values[next]): continue
            if count > 1: result.transform_intervals_curved += 1
            bounds[frame] = 1.0
            if next != 0: bounds[next] = 1.0 if tweens[next] else 0.0
            else: curved_wrap = true
            var span: float = (times[next] - times[frame]) if next != 0 else (animation.length - times[frame])
            var decal: bool = context.decals.get(channel, {}).has(frame)
            for k in range(1, count):
                var pose := pose_at(context, channel, frame, float(k) / count)
                if decal: pose = decal_pose(context, channel, frame, float(k) / count, pose)
                extra[times[frame] + span * float(k) / count] = pose
                result.transform_subkeys += 1
            if rebased:
                # The part arrives at its re-based end just before the source key
                # and holds it (transition 0) until that key, where the source pose
                # and mesh take over together: the mesh switch is a discrete key at
                # the same time, so no sample can draw one without the other.
                extra[times[frame] + span - REBASE_KEY_GAP] = end_pose(context, channel, frame)
                held_ends[times[frame] + span - REBASE_KEY_GAP] = true
                result.transform_intervals_rebased += 1
        for part in ["basis:x", "basis:y", "basis:z", "origin"]:
            var components := []
            for value in values: components.append(component(value, part))
            var track := animation.add_track(Animation.TYPE_VALUE)
            animation.track_set_path(track, NodePath("%s:%s" % [path, part]))
            animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
            animation.value_track_set_update_mode(track, Animation.UPDATE_CONTINUOUS)
            var keys := linear_keys(times, components, tweens)
            for key in keys.keys: animation.track_insert_key(track, key[0], key[1], key[2])
            for frame in bounds: animation.track_insert_key(track, times[frame], components[frame], bounds[frame])
            for time in extra: animation.track_insert_key(track, time, component(extra[time], part), 0.0 if held_ends.has(time) else 1.0)
            animation.track_set_interpolation_loop_wrap(track, keys.wrap or curved_wrap)
    result.transform_intervals_mirror_fallback = context.mirror
    return result

## Re-basing (common-space motion). The source sometimes turns a part's
## transform by a large angle between two frames while the drawn shape barely
## moves: the part is symmetric enough, or its next frame mesh is authored in a
## turned basis, that the turned pose draws nearly the same points (Gogood's
## cape turns 170-180 degrees between frames that both draw it behind him;
## spinning effect meshes). The transform tween follows the source's point
## correspondence (vertex i to vertex i) and swings the part around the body
## for the whole interval; everything parented to it is carried along.
##
## For each admitted interval of a drawn part, two explanations of the next
## frame's drawn points are compared in the source parent's space (the space
## the interval is blended in), each by mean point travel over the interval
## plus mean distance left between its end and the next frame's points:
##   index  the source correspondence: the frame's points under the next pose
##   set    the smallest rigid motion that best aligns the frame's drawn points
##          to the next frame's (ICP from the centroid shift)
## Where the set explanation is cheaper (by more than REBASE_TIE), the part
## follows that motion over the interval (its mesh stays the frame's mesh) and
## the source pose and mesh take over at the next key, drawing the same shape
## within the set fit. Children are blended against the parent's re-based end,
## so they keep their own motion. Every source key is unchanged. Where both
## explanations agree (any part that is not symmetric under the turn, e.g. an
## arm turning 85 degrees) nothing changes: ICP finds the same motion.
const REBASE_TIE := 0.01           # metres; equal explanations keep the source correspondence
const REBASE_ICP_ITERATIONS := 15
const REBASE_POINTS := 64          # points sampled per frame mesh for the comparison
const REBASE_KEY_GAP := 0.0001     # seconds between the re-based end and the source key
var part_points := {}              # actor scene path -> channel -> slot -> PackedVector3Array

func rebase_plan(classic: Animation, rig: Dictionary, times: PackedFloat64Array, frames: int, looped: bool, gates: Variant, parent_runs: Variant) -> Dictionary:
    var plan := {"ends": {}, "carriers": {}, "decals": {}}
    if frames < 2 or (rig.actors as Array).is_empty(): return plan
    var points := channel_part_points(str(rig.actors[0]))
    var triangles: Dictionary = part_triangles[str(rig.actors[0])]
    var context := {"values": {}, "tweens": {}, "parents": {}, "frames": frames, "ends": plan.ends, "carriers": {}, "decals": {}, "slots": {}, "decided": {}}
    for track in classic.get_track_count():
        if classic.track_get_type(track) != Animation.TYPE_VALUE: continue
        var path := str(classic.track_get_path(track))
        if not (path.begins_with("Channels/channel_") and path.ends_with(":transform") and path.count("/") == 1): continue
        var channel := path.get_slice(":", 0).trim_prefix("Channels/channel_")
        var values := []
        for time in times: values.append(classic.value_track_interpolate(track, time))
        var tweens := []
        for frame in frames: tweens.append(gate(gates, channel, frame) and (frame + 1 < frames or looped))
        context.values[channel] = values
        context.tweens[channel] = tweens
        context.slots[channel] = Lib.frame_slots(classic, channel, times)
    if parent_runs is Dictionary:
        for channel in parent_runs:
            var parents := PackedStringArray()
            for run in parent_runs[channel]:
                for count in int(run[1]): parents.append(str(run[0]))
            if parents.size() == frames: context.parents[channel] = parents
    for channel in context.values:
        if not points.has("channel_" + channel): continue
        for frame in frames: decide_rebase(context, points, channel, frame)
    for frame in frames: decide_carriers(context, points, triangles, frame)
    plan.carriers = context.carriers
    plan.decals = context.decals
    return plan

## Surface decals. Eyes, pupils and mouths are flat pieces drawn a few
## millimetres above a larger part they are not parented to in the source
## (Gogood's eyes sit on his head but hang from the neck). Blended on their own
## screw they cut a chord through the curved face between keys: the eyes sank
## into it and vanished. A decal is a flat leaf part (nothing hangs from it
## in the frame's source hierarchy; thinnest extent at most
## DECAL_FLAT of its largest) at most a quarter the size of the drawn part it
## lies on, whose centre is within DECAL_REACH of its own size from that part's
## surface at both keys. Over such an interval it is blended relative to the
## part it lies on, and its distance from that surface is carried
## (unsigned, along the line from its nearest surface point) linearly between the two keys' values (DECAL_SEGMENTS sub-keys), so it
## slides over the surface as its keys say instead of through it. Its source
## keys are unchanged.
const DECAL_FLAT := 0.15
const DECAL_SIZE := 4.0
const DECAL_REACH := 0.25
const DECAL_SEGMENTS := 8
var part_triangles := {}           # actor scene path -> channel -> slot -> PackedVector3Array (3 per triangle)

func decide_carriers(context: Dictionary, points: Dictionary, triangles: Dictionary, frame: int) -> void:
    var next := (frame + 1) % int(context.frames)
    var drawn := {}       # channel -> [actor-space bounds at frame, local points, flat]
    for channel in context.values:
        var meshes: Dictionary = points.get("channel_" + channel, {})
        var slot: int = context.slots[channel][frame]
        if not meshes.has(slot) or not meshes.has(context.slots[channel][next]): continue
        var local: PackedVector3Array = meshes[slot]
        var local_box := AABB(local[0], Vector3.ZERO)
        for p in local: local_box = local_box.expand(p)
        var extent := local_box.size
        var flat := minf(extent.x, minf(extent.y, extent.z)) <= DECAL_FLAT * maxf(extent.x, maxf(extent.y, extent.z))
        var world := Lib.transformed(local, context.values[channel][frame])
        var box := AABB(world[0], Vector3.ZERO)
        for p in world: box = box.expand(p)
        drawn[channel] = [box, local, flat]
    # A decal is a leaf: a part other parts hang from is structure, not a decal.
    var parents_here := {}
    for child in context.parents:
        parents_here[(context.parents[child] as PackedStringArray)[frame]] = true
    for channel in drawn:
        if not drawn[channel][2] or not context.tweens[channel][frame] or parents_here.has(channel): continue
        var box: AABB = drawn[channel][0]
        var size := box.size.length()
        var centre := Lib.centroid(drawn[channel][1])
        var best := ""
        var best_reach := DECAL_REACH * size
        var best_entry := {}
        for candidate in drawn:
            if candidate == channel: continue
            var other: AABB = drawn[candidate][0]
            if other.size.length() < DECAL_SIZE * size or not other.grow(size).encloses(box): continue
            if not context.tweens[candidate][frame] and end_pose(context, candidate, frame) != context.values[candidate][frame]: continue
            var surfaces: Dictionary = triangles.get("channel_" + candidate, {})
            var tris_a: Variant = surfaces.get(int(context.slots[candidate][frame]))
            var tris_b: Variant = surfaces.get(int(context.slots[candidate][next]))
            if tris_a == null or tris_b == null: continue
            var c0: Vector3 = context.values[channel][frame] * centre
            var c1: Vector3 = end_pose(context, channel, frame) * centre
            var d0 := Lib.surface_distance(c0, tris_a, context.values[candidate][frame])
            var d1 := Lib.surface_distance(c1, tris_b, end_pose(context, candidate, frame))
            var reach := maxf(absf(d0), absf(d1))
            if reach > best_reach or depends_on(context, candidate, channel, frame): continue
            best_reach = reach
            best = candidate
            best_entry = {"carrier": candidate, "triangles": tris_a, "centre": centre, "from": d0, "to": d1}
        if best.is_empty(): continue
        if not context.carriers.has(channel): context.carriers[channel] = {}
        context.carriers[channel][frame] = best
        if not context.decals.has(channel): context.decals[channel] = {}
        context.decals[channel][frame] = best_entry

## The decal's pose at fraction s, moved along its carrier's surface normal so
## that its centre keeps the surface distance blended from the keys.
func decal_pose(context: Dictionary, channel: String, frame: int, s: float, pose: Transform3D) -> Transform3D:
    var entry: Dictionary = context.decals[channel][frame]
    var carrier := pose_at(context, entry.carrier, frame, s)
    var centre: Vector3 = pose * (entry.centre as Vector3)
    var hit := Lib.surface_hit(centre, entry.triangles, carrier)
    var want := lerpf(entry.from, entry.to, s)
    return Transform3D(pose.basis, pose.origin + (hit[1] as Vector3) * (want - float(hit[0])))

## Does `channel`'s in-between (through its parents/carriers) use `other`?
func depends_on(context: Dictionary, channel: String, other: String, frame: int) -> bool:
    var seen := {}
    var current := channel
    while current != "" and not seen.has(current):
        if current == other: return true
        seen[current] = true
        current = relative_parent(context, current, frame)
    return false

## Decide one interval (parents first, since a child is compared in its
## parent's re-based space).
func decide_rebase(context: Dictionary, points: Dictionary, channel: String, frame: int) -> void:
    var key := "%s|%d" % [channel, frame]
    if context.decided.has(key): return
    context.decided[key] = true
    if not context.tweens[channel][frame]: return
    var parent := relative_parent(context, channel, frame)
    if parent != "": decide_rebase(context, points, parent, frame)
    parent = relative_parent(context, channel, frame)
    var next := (frame + 1) % int(context.frames)
    var a: Transform3D = context.values[channel][frame]
    var b: Transform3D = context.values[channel][next]
    var parent_a := Transform3D.IDENTITY
    var parent_b := Transform3D.IDENTITY
    if parent != "":
        parent_a = context.values[parent][frame]
        parent_b = end_pose(context, parent, frame)
    var local_a := parent_a.affine_inverse() * a
    var local_b := parent_b.affine_inverse() * b
    if local_a.is_equal_approx(local_b): return
    var slot_a: int = context.slots[channel][frame]
    var slot_b: int = context.slots[channel][next]
    var meshes: Dictionary = points.get("channel_" + channel, {})
    if not meshes.has(slot_a) or not meshes.has(slot_b): return
    var mesh_a: PackedVector3Array = meshes[slot_a]
    var mesh_b: PackedVector3Array = meshes[slot_b]
    var drawn_a := Lib.transformed(mesh_a, local_a)
    var drawn_b := Lib.transformed(mesh_b, local_b)
    var index_end := Lib.transformed(mesh_a, local_b)
    var index_travel := Lib.mean_distance(drawn_a, index_end)
    var index_cost := index_travel + (0.0 if slot_a == slot_b else Lib.chamfer(index_end, drawn_b))
    # A rigid motion that carries the points onto the next frame's travels at
    # least as far as their centroid (mean |Ex - x| >= |mean(Ex - x)|), so no
    # set explanation can beat an index cost already within the tie of that.
    var centroid_move := Lib.centroid(drawn_a).distance_to(Lib.centroid(drawn_b))
    if index_cost <= centroid_move + REBASE_TIE: return
    var motion := Lib.icp(drawn_a, drawn_b, REBASE_ICP_ITERATIONS)
    var set_end := Lib.transformed(drawn_a, motion)
    var set_cost := Lib.mean_distance(drawn_a, set_end) + Lib.chamfer(set_end, drawn_b)
    if set_cost >= index_cost - REBASE_TIE: return
    if not context.ends.has(channel): context.ends[channel] = {}
    context.ends[channel][frame] = parent_b * motion * local_a

## Channel-space points of every part slot of an actor scene's channels, at
## most REBASE_POINTS each (evenly strided), cached per scene; their full
## triangles go to part_triangles.
func channel_part_points(actor_path: String) -> Dictionary:
    if part_points.has(actor_path): return part_points[actor_path]
    var out := {}
    var triangles := {}
    var actor := (load(actor_path) as PackedScene).instantiate() as Node3D
    var channels := actor.get_node_or_null("Channels")
    if channels != null:
        for channel in channels.get_children():
            if not channel is Node3D: continue
            var slots := {}
            var surfaces := {}
            for part in channel.get_children():
                if not str(part.name).begins_with("part_"): continue
                var all := PackedVector3Array()
                var tris := PackedVector3Array()
                for found in part.find_children("*", "MeshInstance3D", true, false):
                    var instance := found as MeshInstance3D
                    if instance.mesh == null: continue
                    var to_channel := Transform3D.IDENTITY
                    var node: Node = instance
                    while node != null and node != channel:
                        if node is Node3D: to_channel = (node as Node3D).transform * to_channel
                        node = node.get_parent()
                    for surface in instance.mesh.get_surface_count():
                        var arrays := instance.mesh.surface_get_arrays(surface)
                        var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
                        for p in vertices: all.append(to_channel * p)
                        if arrays[Mesh.ARRAY_INDEX] == null:
                            for p in vertices: tris.append(to_channel * p)
                        else:
                            for i in (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array): tris.append(to_channel * vertices[i])
                if all.is_empty(): continue
                surfaces[int(str(part.name).trim_prefix("part_"))] = tris
                var stride := maxi(1, ceili(float(all.size()) / REBASE_POINTS))
                var sampled := PackedVector3Array()
                for i in range(0, all.size(), stride): sampled.append(all[i])
                slots[int(str(part.name).trim_prefix("part_"))] = sampled
            if not slots.is_empty(): out[str(channel.name)] = slots
            if not surfaces.is_empty(): triangles[str(channel.name)] = surfaces
    actor.free()
    part_points[actor_path] = out
    part_triangles[actor_path] = triangles
    return out

func component(transform: Transform3D, part: String) -> Vector3:
    match part:
        "basis:x": return transform.basis.x
        "basis:y": return transform.basis.y
        "basis:z": return transform.basis.z
    return transform.origin

## Do `segments` straight pieces through the curve's own samples stay within
## tolerance of the curve at every sample?
func within_tolerance(curve: Array, segments: int) -> bool:
    var per := CURVE_SAMPLES / segments
    for sample in CURVE_SAMPLES + 1:
        var piece := mini(sample / per, segments - 1)
        var a: Transform3D = curve[piece * per]
        var b: Transform3D = curve[(piece + 1) * per]
        var t := float(sample - piece * per) / per
        var exact: Transform3D = curve[sample]
        if exact.origin.distance_to(a.origin.lerp(b.origin, t)) > CURVE_ORIGIN_TOLERANCE: return false
        for column in 3:
            var want: Vector3 = exact.basis[column]
            if want.distance_to((a.basis[column] as Vector3).lerp(b.basis[column], t)) > CURVE_BASIS_TOLERANCE * maxf(want.length(), 0.000001): return false
    return true

## The parent the interval is blended relative to: the frame's source parent,
## when that parent is itself tweened (or still) over the interval.
func relative_parent(context: Dictionary, channel: String, frame: int) -> String:
    var carrier: Variant = context.get("carriers", {}).get(channel, {}).get(frame)
    if carrier != null: return carrier
    var parents: PackedStringArray = context.parents.get(channel, PackedStringArray())
    if parents.is_empty(): return ""
    var parent: String = parents[frame]
    if parent == "" or not context.values.has(parent): return ""
    var values: Array = context.values[parent]
    if end_pose(context, parent, frame) == values[frame] or context.tweens[parent][frame]: return parent
    return ""

## Where an interval of `channel` ends: the next source pose, or the re-based
## end (rebase_plan) the part reaches before the source re-bases it.
func end_pose(context: Dictionary, channel: String, frame: int) -> Transform3D:
    var override: Variant = context.ends.get(channel, {}).get(frame)
    if override != null: return override
    return context.values[channel][(frame + 1) % int(context.frames)]

## Composed pose of `channel` at fraction s of interval `frame`; exact keys at both ends.
func pose_at(context: Dictionary, channel: String, frame: int, s: float) -> Transform3D:
    var values: Array = context.values[channel]
    var a: Transform3D = values[frame]
    var b := end_pose(context, channel, frame)
    if s <= 0.0 or not context.tweens[channel][frame] or a == b: return a
    if s >= 1.0: return b
    var cache_key := "%s|%d|%s" % [channel, frame, str(s)]
    if context.cache.has(cache_key): return context.cache[cache_key]
    var parent := relative_parent(context, channel, frame)
    var pose: Transform3D
    if parent != "":
        var parents: Array = context.values[parent]
        var local_a: Transform3D = (parents[frame] as Transform3D).affine_inverse() * a
        var local_b: Transform3D = end_pose(context, parent, frame).affine_inverse() * b
        pose = pose_at(context, parent, frame, s) * blend_rigid(context, local_a, local_b, s)
    else:
        pose = blend_rigid(context, a, b, s)
    context.cache[cache_key] = pose
    return pose

## The rigid part (rotation, from a polar decomposition) follows a screw: the
## constant-twist motion from a's rigid frame to b's, a fraction s of the turn
## about one fixed axis plus the same fraction of the slide along it. Stretch/
## shear (what remains of the basis once the rotation is factored out) is
## blended linearly.
##
## A screw does not depend on where a part's mesh origin happens to be. The
## earlier blend (slerp about the part's own origin, origin moved in a straight
## line) did: a part whose origin is away from what it turns about cut a chord,
## and every child of a parent that re-bases (turns ~180 degrees with the
## child's local frame turning back) collapsed through the parent's origin
## between the two keys (Gogood's head and face leaving the body by up to
## 0.6 m in state_29, eyes sliding into the face). With screws, a child whose
## composed pose does not change between two keys stays put, whatever its
## parent does, because the parent's twist and the child's local twist are
## exact inverses (both are powers of the same rigid delta).
func blend_rigid(context: Dictionary, a: Transform3D, b: Transform3D, s: float) -> Transform3D:
    if signf(a.basis.determinant()) != signf(b.basis.determinant()):
        # A mirror flip has no rotation path; keep the component-wise blend.
        context.mirror += 1
        return Transform3D(Basis(a.basis.x.lerp(b.basis.x, s), a.basis.y.lerp(b.basis.y, s), a.basis.z.lerp(b.basis.z, s)), a.origin.lerp(b.origin, s))
    var rotation_a := Lib.polar_rotation(a.basis)
    var rotation_b := Lib.polar_rotation(b.basis)
    var stretch_a := rotation_a.transposed() * a.basis
    var stretch_b := rotation_b.transposed() * b.basis
    var stretch := Basis(stretch_a.x.lerp(stretch_b.x, s), stretch_a.y.lerp(stretch_b.y, s), stretch_a.z.lerp(stretch_b.z, s))
    var twist := Lib.screw(Transform3D(rotation_a, a.origin), Transform3D(rotation_b, b.origin), s)
    return Transform3D(twist.basis * stretch, twist.origin)

## An inherited scene of the accepted actor scene: the classic nodes and the
## classic default library stay as they are; group nodes, the per-channel
## `Tween` selectors with their transition meshes and the alternate libraries
## are the only additions.
func write_actor_scene(actor_path: String, directory: String, rig: Dictionary, nodes: Dictionary, mesh_paths: Dictionary, library_paths: Dictionary) -> Dictionary:
    var classic := load(actor_path) as PackedScene
    if classic == null: return {"error": "cannot load " + actor_path}
    var actor := classic.instantiate() as Node3D
    var root_name := str(actor.name)
    var lines := PackedStringArray()
    # Like the converter's own text output, references are by path only.
    # (An Array, not a packed array: the helper below appends to it.)
    var externals: Array[String] = ["[ext_resource type=\"PackedScene\" path=\"%s\" id=\"classic\"]" % actor_path]
    var selector_declared := false
    var mesh_ids := {}
    var body := PackedStringArray()
    body.append("[node name=\"%s\" instance=ExtResource(\"classic\")]\n" % root_name)
    var added := []
    var inputs := [actor_path]
    var problem := ""

    var mesh_node := func(name: String, parent: String, channel_node: Node, slot: int, mesh_path: String, metadata: String) -> String:
        var visual := channel_node.get_node_or_null("part_%d/payload_%d/Visual" % [slot, slot]) as MeshInstance3D
        if visual == null: return ""
        # Channel-relative placement of the frame mesh (anchor * payload * visual).
        var local := Transform3D.IDENTITY
        var walk: Node3D = visual
        while walk != channel_node:
            local = walk.transform * local
            walk = walk.get_parent() as Node3D
        if not mesh_ids.has(mesh_path):
            mesh_ids[mesh_path] = "mesh_%d" % (mesh_ids.size() + 1)
            externals.append("[ext_resource type=\"ArrayMesh\" path=\"%s\" id=\"%s\"]" % [mesh_path, mesh_ids[mesh_path]])
            inputs.append(mesh_path)
        var text := "[node name=\"%s\" type=\"MeshInstance3D\" parent=\"%s\"]\n" % [name, parent]
        if local != Transform3D.IDENTITY: text += "transform = %s\n" % var_to_str(local)
        text += "visible = false\n"
        text += "layers = %d\n" % visual.layers
        if visual.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON: text += "cast_shadow = %d\n" % visual.cast_shadow
        text += "mesh = ExtResource(\"%s\")\n" % mesh_ids[mesh_path]
        text += metadata
        return text

    var channels: Array = nodes.exact.keys()
    for channel in nodes.tween:
        if not channels.has(channel): channels.append(channel)
    channels.sort_custom(func(a, b): return int(a) < int(b))
    for channel in channels:
        var channel_node := actor.get_node_or_null("Channels/channel_%s" % channel)
        if channel_node == null:
            problem = "%s has no channel_%s" % [actor_path, channel]
            break
        for entry in nodes.exact.get(channel, []):
            var group: Dictionary = entry_by_id(rig.groups, entry.group)
            var text: String = mesh_node.call(entry.node, "Channels/channel_%s" % channel, channel_node, int(group.base.slots[0]), mesh_paths[entry.group], "metadata/morph_group = \"%s\"\n" % entry.group)
            if text.is_empty(): problem = "%s channel_%s has no classic visual for slot %s" % [actor_path, channel, str(group.base.slots[0])]
            body.append(text)
            added.append("Channels/channel_%s/%s" % [channel, entry.node])
        if nodes.tween.has(channel):
            if not selector_declared:
                selector_declared = true
                externals.append("[ext_resource type=\"Script\" path=\"%s\" id=\"tween_parts\"]" % TWEEN_PARTS)
                inputs.append(TWEEN_PARTS)
            body.append("[node name=\"Tween\" type=\"Node3D\" parent=\"Channels/channel_%s\"]\nscript = ExtResource(\"tween_parts\")\nmetadata/tween_parts = true\n" % channel)
            added.append("Channels/channel_%s/Tween" % channel)
            var written := {}
            var slots: Array = nodes.tween[channel].keys()
            slots.sort()
            for slot in slots:
                var entry: Dictionary = nodes.tween[channel][slot]
                if written.has(entry.node): continue
                written[entry.node] = true
                var text: String = mesh_node.call(entry.node, "Channels/channel_%s/Tween" % channel, channel_node, int(entry.base_slot), mesh_paths[entry.group], "metadata/tween_source_slot = %d\n" % int(entry.base_slot))
                if text.is_empty(): problem = "%s channel_%s has no classic visual for slot %d" % [actor_path, channel, int(entry.base_slot)]
                body.append(text)
                added.append("Channels/channel_%s/Tween/%s" % [channel, entry.node])
    actor.free()
    if not problem.is_empty(): return {"error": problem}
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
    lines.append("\n".join(PackedStringArray(externals)) + "\n")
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
        var node := actor.get_node_or_null(node_path)
        if node == null:
            problem = "missing node " + node_path
        elif str(node_path).ends_with("/Tween"):
            if not node.has_meta("tween_parts") or node.get_script() == null: problem = "tween selector without its script: " + node_path
        elif not (node is MeshInstance3D) or (node as MeshInstance3D).mesh == null or ((node as MeshInstance3D).mesh as ArrayMesh).get_blend_shape_count() == 0:
            problem = "missing morph mesh on " + node_path
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    if not player.has_animation_library(&""): problem = "classic default library lost"
    for mode in modes:
        if not player.has_animation_library(StringName(mode)): problem = "library %s not attached" % mode
    actor.free()
    return problem

func entry_by_id(entries: Array, id: String) -> Dictionary:
    for entry in entries:
        if entry.id == id: return entry
    return {}
