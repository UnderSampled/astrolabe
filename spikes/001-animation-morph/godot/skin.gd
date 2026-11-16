extends SceneTree
## Consolidated alternate: one rigidly skinned character per rig, built from
## the KNOWN channel transforms and part meshes (no inferred bones, no fitted
## weights). Writes, beside the morph alternates:
##
##   skinned/skeleton: Skeleton3D, one bone per source channel in the source
##     parent hierarchy (the parent a channel has most often in the clips' own
##     hierarchy tables), a child "shape" bone only for channels whose local
##     key has a sheared stretch, and one leaf bone per frame mesh it shows.
##   skinned/body.mesh.res: every frame mesh without a transition, merged into
##     one surface per material; each vertex 100% weighted to its leaf bone.
##   skinned/morphs.mesh.res: the frame meshes that have transition shapes,
##     merged the same way, with those shapes in bind space.
##   skinned/skin.tres, skinned.animations.res (stepped, the faithful frames),
##     skinned_smooth.animations.res (the opt-in tween), and a standalone scene.
##
## Bone poses carry the channel motion; a leaf bone's scale (1 shown, 0 hidden)
## carries which frame mesh a channel shows, so a change of UVs, triangles,
## point count or material still happens at the source frame. A sheared key
## S = U D U^T is exact as bone (rotation R U, scale D) with child (rotation U^T).
##
##   godot --headless --path <preview> --script res://spike/skin.gd -- --rig <key> [--rig ...]

const Lib := preload("res://spike/morph_lib.gd")
const SHEAR := 0.00001
const SHAPE_STEPS := 8
const ANISOTROPY := 1.01   # 1% uneven stretch: skinned normals within about 0.3 degrees
# Godot skins normals with the bone matrix itself, not its inverse transpose,
# so a merged part is lit exactly only while its channel keeps the rest pose's
# metric (C^T C proportional to the rest's). By default a part whose channel
# ever stretches unevenly stays a separate mesh instance on its bone, which
# Godot lights with the proper normal matrix; --merge-stretched merges it
# anyway (positions exact, lighting approximate on the stretched keys).
var merge_stretched := false
var dropped_shear := 0.0   # largest off-diagonal stretch dropped on a channel without a shape bone

func _initialize() -> void:
    var code: int = await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var keys := []
    var i := 0
    while i < args.size():
        if args[i] == "--rig":
            keys.append(args[i + 1]); i += 1
        if args[i] == "--merge-stretched": merge_stretched = true
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    # Other rigs' entries of an earlier run stay; the converted ones are replaced.
    var report := {"rigs": []}
    if FileAccess.file_exists("res://report/skin.json"):
        for entry in Lib.read_json("res://report/skin.json").rigs:
            if not keys.has(entry.rig): report.rigs.append(entry)
    var started := Time.get_ticks_msec()
    for rig in correlation.rigs:
        if not keys.has(rig.key): continue
        var result: Dictionary = await convert_rig(rig)
        report.rigs.append(result)
        print("skin %s: %s" % [rig.key, JSON.stringify(result.summary)])
        if result.has("error"):
            push_error("skin %s: %s" % [rig.key, result.error])
            return 1
    report["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
    Lib.write_json("res://report/skin.json", report)
    return 0

func convert_rig(rig: Dictionary) -> Dictionary:
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var out := directory + "/skinned"
    var classic_path: String = rig.actors[0]
    var actor := Lib.presentation_actor(load(classic_path))
    actor.set("suppress_cues", true)
    get_root().add_child(actor)
    await process_frame
    actor.set_process(false)
    actor.set_physics_process(false)
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    var classic_library := player.get_animation_library(&"")
    var smooth_path := directory + "/smooth.animations.res"
    var smooth_library: AnimationLibrary = load(smooth_path) if ResourceLoader.exists(smooth_path) else null
    var to_actor := actor.global_transform.affine_inverse()
    var channel_nodes := {}
    for node in actor.get_node("Channels").get_children():
        if str(node.name).begins_with("channel_"): channel_nodes[str(node.name).trim_prefix("channel_")] = node
    # Rest pose: the accepted scene's own saved pose (what the editor shows).
    var rest := {}
    for channel in channel_nodes:
        rest[channel] = to_actor * (channel_nodes[channel] as Node3D).global_transform
        # Any invertible rest binds the same; a collapsed one is replaced.
        if absf((rest[channel] as Transform3D).basis.determinant()) < 0.000000001: rest[channel] = Transform3D(Basis(), (rest[channel] as Transform3D).origin)

    # Per clip: composed channel poses at the source frames, and what is shown.
    var clips := {}
    var used := {}
    for name in classic_library.get_animation_list():
        var animation := classic_library.get_animation(name)
        var frames := int(animation.get_meta("source_frames", 1))
        var times := Lib.frame_times(frames, float(animation.get_meta("source_fps", 0.0)))
        var clip := {"animation": animation, "frames": frames, "times": times, "composed": {}, "shown": {}}
        for channel in channel_nodes:
            var path := "Channels/channel_%s" % channel
            if animation.find_track(NodePath(path + ":transform"), Animation.TYPE_VALUE) >= 0:
                clip.composed[channel] = Lib.frame_values(animation, path + ":transform", times, Transform3D())
            if animation.find_track(NodePath(path + ":active_part"), Animation.TYPE_VALUE) < 0: continue
            var parts := Lib.frame_values(animation, path + ":active_part", times, &"")
            var opacity := Lib.frame_values(animation, path + ":active_opacity", times, 255)
            var sampled := Lib.frame_values(animation, path + ":sample_visibility", times, -1)
            var shown := []
            var visible := true
            for frame in frames:
                # A negative sample keeps the previous visibility (no object sample).
                if int(sampled[frame]) >= 0: visible = int(sampled[frame]) != 0
                var part := str(parts[frame])
                var slot := int(part.trim_prefix("part_")) if part.begins_with("part_") and int(opacity[frame]) > 0 and visible else -1
                shown.append(slot)
                if slot >= 0:
                    if not used.has(channel): used[channel] = {}
                    used[channel][slot] = true
            clip.shown[channel] = shown
        clips[str(name)] = clip

    # Bone hierarchy: the source parent a channel has most often, kept only
    # where that parent is keyed in every clip that keys the channel.
    var counts := {}
    for clip_name in rig.get("tween_parents", {}):
        for channel in rig.tween_parents[clip_name]:
            for run in rig.tween_parents[clip_name][channel]:
                if str(run[0]) == "" or not channel_nodes.has(str(run[0])): continue
                if not counts.has(channel): counts[channel] = {}
                counts[channel][str(run[0])] = int(counts[channel].get(str(run[0]), 0)) + int(run[1])
    var parent_of := {}
    for channel in channel_nodes:
        var best := ""
        for candidate in counts.get(channel, {}):
            if best == "" or counts[channel][candidate] > counts[channel][best]: best = candidate
        parent_of[channel] = best
    # A bone parent must also move with its child: still or tweened on every
    # interval the child tweens (a held parent would step under the child).
    var changed := true
    while changed:
        changed = false
        for clip_name in clips:
            var clip: Dictionary = clips[clip_name]
            var gates: Dictionary = rig.tween_gates.get(clip_name, {})
            for channel in clip.composed:
                var parent: String = parent_of[channel]
                if parent == "": continue
                var keep: bool = clip.composed.has(parent)
                if keep:
                    var flags: String = gates.get(channel, "")
                    var parent_flags: String = gates.get(parent, "")
                    for frame in clip.frames:
                        var next: int = (frame + 1) % int(clip.frames)
                        var tweened: bool = frame < flags.length() and flags[frame] == "1"
                        var parent_still: bool = clip.composed[parent][frame] == clip.composed[parent][next]
                        var parent_tweened: bool = frame < parent_flags.length() and parent_flags[frame] == "1"
                        if tweened and not parent_still and not parent_tweened:
                            keep = false
                            break
                if not keep:
                    parent_of[channel] = ""
                    changed = true
    for channel in channel_nodes:
        # No cycles: walk up; a channel met twice is made a root.
        var seen := {channel: true}
        var at: String = parent_of[channel]
        while at != "":
            if seen.has(at):
                parent_of[channel] = ""
                break
            seen[at] = true
            at = parent_of[at]

    # Local keys, and which channels need a shape bone.
    var sheared := {}
    for clip in clips.values():
        var locals := {}
        for channel in clip.composed:
            var transforms := []
            for frame in clip.frames:
                var local: Transform3D = clip.composed[channel][frame]
                if parent_of[channel] != "": local = (clip.composed[parent_of[channel]][frame] as Transform3D).affine_inverse() * local
                if decompose(local, true, Basis()).sheared: sheared[channel] = true
                transforms.append(local)
            locals[channel] = transforms
        clip["locals"] = locals
    var rest_poses := {}
    for channel in channel_nodes:
        var local: Transform3D = rest[channel]
        if parent_of[channel] != "": local = (rest[parent_of[channel]] as Transform3D).affine_inverse() * local
        if decompose(local, true, Basis()).sheared: sheared[channel] = true
    for channel in channel_nodes:
        var local: Transform3D = rest[channel]
        if parent_of[channel] != "": local = (rest[parent_of[channel]] as Transform3D).affine_inverse() * local
        rest_poses[channel] = decompose(local, sheared.has(channel), Basis())

    # Geometry units: one per frame mesh a channel shows (a transition mesh
    # stands for every slot that aliases it), captured from the accepted actor.
    var morph_of := {}
    for transition in rig.get("transitions", []):
        for channel in transition.channels:
            for slot in transition.base.slots:
                if not morph_of.has(channel): morph_of[channel] = {}
                morph_of[channel][int(slot)] = transition
    var candidates := []
    var candidate_index := {}
    for channel in used:
        var slots: Array = used[channel].keys()
        slots.sort()
        for slot in slots:
            var transition: Variant = morph_of.get(channel, {}).get(slot)
            var id: String = ("c%s_%s" % [channel, transition.id]) if transition != null else ("c%s_part_%d" % [channel, slot])
            if not candidate_index.has(id):
                candidate_index[id] = candidates.size()
                candidates.append({"id": id, "channel": channel, "slot": slot, "slots": [], "transition": transition, "items": [], "sprites": []})
            candidates[candidate_index[id]].slots.append(slot)
    for unit in candidates:
        var channel_node := channel_nodes[unit.channel] as Node3D
        channel_node.visible = true
        channel_node.set("active_opacity", 255)
        channel_node.set("active_part", StringName("part_%d" % unit.slot))
        var to_channel := (to_actor * channel_node.global_transform).affine_inverse()
        for item in Lib.drawn_instances(actor, {unit.channel: true}):
            var instance := item.node as MeshInstance3D
            if not (instance.mesh is ArrayMesh):
                # A source sprite (sprite.gd views of camera-facing quads): Godot
                # orients a billboard per mesh instance, so it cannot be merged.
                var root_node: Node = instance
                while root_node != null and not str(root_node.name).begins_with("Sprite_"): root_node = root_node.get_parent()
                if root_node == null: return {"error": "unit %s draws a %s outside a sprite" % [unit.id, instance.mesh.get_class()], "summary": {}}
                if not unit.sprites.any(func(entry): return entry.node == root_node):
                    unit.sprites.append({"node": root_node, "name": "%s_sprite_%d" % [unit.id, unit.sprites.size()],
                        "placement": to_channel * to_actor * (root_node as Node3D).global_transform})
                continue
            var materials := []
            for surface in instance.mesh.get_surface_count(): materials.append(instance.get_active_material(surface))
            unit.items.append({"mesh": instance.mesh, "materials": materials, "placement": to_channel * (item.transform as Transform3D),
                "layers": instance.layers, "cast_shadow": instance.cast_shadow})
    # How unevenly each channel stretches against its rest pose (see ANISOTROPY).
    var anisotropy := {}
    var stretch_clips := {}
    var stretched_keys := 0
    var keys_total := 0
    for clip_name in clips:
        var clip: Dictionary = clips[clip_name]
        clip["stretched"] = {}
        for channel in clip.composed:
            var flags := []
            for frame in clip.frames:
                var value := metric_anisotropy(clip.composed[channel][frame], rest[channel])
                flags.append(value > ANISOTROPY)
                keys_total += 1
                if value > ANISOTROPY:
                    stretched_keys += 1
                    stretch_clips[clip_name] = maxf(float(stretch_clips.get(clip_name, 1.0)), value)
                anisotropy[channel] = maxf(float(anisotropy.get(channel, 1.0)), value)
            clip.stretched[channel] = flags
    var rest_stretch := {}
    for channel in rest:
        var own := metric_anisotropy(rest[channel], Transform3D())
        if own > ANISOTROPY: rest_stretch[channel] = own
    var units := []
    var unit_of := {}
    var fallback_reasons := {}
    for unit in candidates:
        if unit.items.is_empty() and unit.sprites.is_empty(): continue
        var reason := ""
        # A part whose channel stretches unevenly on some keys is merged, and
        # also kept as a separate copy on its bone that is shown instead on
        # exactly those keys (and the tween intervals touching them).
        unit["stretch_copy"] = not merge_stretched and not unit.items.is_empty() and float(anisotropy.get(unit.channel, 1.0)) > ANISOTROPY
        if unit.items.size() > 1 and unit.transition != null:
            reason = "transition part draws more than one mesh"
        unit["fallback"] = reason
        if reason != "": fallback_reasons[unit.id] = reason
        for slot in unit.slots: unit_of["%s|%d" % [unit.channel, slot]] = units.size()
        units.append(unit)

    # Skeleton, parents before children.
    var skeleton := Skeleton3D.new()
    skeleton.name = "Skeleton"
    var final_bone := {}
    var order := []
    var placed := {}
    while order.size() < channel_nodes.size():
        for channel in channel_nodes:
            if placed.has(channel): continue
            if parent_of[channel] == "" or placed.has(parent_of[channel]):
                order.append(channel)
                placed[channel] = true
    for channel in order:
        var bone := skeleton.add_bone("channel_%s" % channel)
        if parent_of[channel] != "": skeleton.set_bone_parent(bone, final_bone[parent_of[channel]])
        var pose: Dictionary = rest_poses[channel]
        skeleton.set_bone_rest(bone, Transform3D(Basis(pose.rotation).scaled_local(pose.scale), pose.position))
        final_bone[channel] = bone
        if sheared.has(channel):
            var shape := skeleton.add_bone("channel_%s_shape" % channel)
            skeleton.set_bone_parent(shape, bone)
            skeleton.set_bone_rest(shape, Transform3D(Basis(pose.shape), Vector3.ZERO))
            final_bone[channel] = shape
    for unit in units:
        if unit.items.is_empty(): continue  # sprites only: they hang on the channel's bone
        unit["bone"] = skeleton.add_bone(unit.id)
        skeleton.set_bone_parent(unit.bone, final_bone[unit.channel])
        skeleton.set_bone_rest(unit.bone, Transform3D())
    skeleton.reset_bone_poses()

    # Merged meshes in bind space (the rest pose): body and morphing parts.
    var skin := Skin.new()
    var body := MeshBuilder.new()
    var morphs := MeshBuilder.new()
    for unit in units:
        if unit.fallback != "" or unit.items.is_empty(): continue
        var bind := skin.get_bind_count()
        skin.add_named_bind(unit.id, (rest[unit.channel] as Transform3D).affine_inverse())
        var builder := morphs if unit.transition != null else body
        for item in unit.items:
            var placement: Transform3D = (rest[unit.channel] as Transform3D) * (item.placement as Transform3D)
            for surface in (item.mesh as ArrayMesh).get_surface_count():
                var shapes := []
                if unit.transition != null:
                    for shape in unit.transition.shapes:
                        shapes.append({"name": "%s_%s" % [unit.id, shape.name], "arrays": target_arrays(shape, surface)})
                builder.add(unit.id, bind, item.materials[surface], (item.mesh as ArrayMesh).surface_get_arrays(surface), placement, shapes)

    var summary := {"bones": skeleton.get_bone_count(), "channel_bones": channel_nodes.size(), "shape_bones": sheared.size(), "leaf_bones": units.filter(func(u): return not u.items.is_empty()).size(),
        "sprite_only_units": units.filter(func(u): return u.items.is_empty()).size(),
        "root_channels": 0, "units_with_stretch_copy": units.filter(func(u): return u.stretch_copy).size(), "units_merged_body": body.units.size(), "units_merged_morphs": morphs.units.size(), "units_fallback": fallback_reasons.size(),
        "body_surfaces": body.surfaces.size(), "morph_surfaces": morphs.surfaces.size(), "morph_shapes": morphs.shape_names.size(),
        "merged_vertices": body.vertex_count() + morphs.vertex_count(), "clips_stepped": 0, "clips_smooth": 0, "dropped_shear": 0.0}
    for channel in parent_of:
        if parent_of[channel] == "": summary.root_channels += 1
    var body_mesh := body.build()
    var morph_mesh := morphs.build()

    # Clips.
    var stepped := AnimationLibrary.new()
    var smooth := AnimationLibrary.new()
    for name in clips:
        var clip: Dictionary = clips[name]
        stepped.add_animation(StringName(name), build_clip(clip, rig, parent_of, sheared, units, unit_of, null, false))
        summary.clips_stepped += 1
        if smooth_library != null and smooth_library.has_animation(StringName(name)):
            smooth.add_animation(StringName(name), build_clip(clip, rig, parent_of, sheared, units, unit_of, smooth_library.get_animation(StringName(name)), true))
            summary.clips_smooth += 1

    summary.dropped_shear = dropped_shear
    dropped_shear = 0.0
    # Same inputs, same bytes: embedded clips get ids from their names.
    for library in [stepped, smooth]:
        for name in library.get_animation_list(): library.get_animation(name).resource_scene_unique_id = "clip_%s" % name
    # Standalone scene.
    var root := Node3D.new()
    root.name = "%s_skinned" % actor.name
    root.set_meta("source_scene", classic_path)
    root.set_meta("rig", rig.key)
    root.set_meta("units", units.map(func(u): return {"id": u.id, "channel": u.channel, "slots": u.slots, "morph": u.transition != null, "fallback": u.fallback,
        "merged": u.fallback == "" and not u.items.is_empty(), "stretch_copy": u.stretch_copy, "sprites": u.sprites.map(func(e): return e.name)}))
    root.add_child(skeleton)
    skeleton.owner = root
    var paths := {"body": out + "/body.mesh.res", "morphs": out + "/morphs.mesh.res", "skin": out + "/skin.tres",
        "skinned": out + "/skinned.animations.res", "skinned_smooth": out + "/skinned_smooth.animations.res", "scene": out + "/%s_skinned.tscn" % actor.name}
    for item in [[body_mesh, paths.body], [morph_mesh, paths.morphs], [skin, paths.skin], [stepped, paths.skinned], [smooth, paths.skinned_smooth]]:
        var error := Lib.save_resource(item[0], item[1])
        if error != OK: return {"error": "cannot save %s (%d)" % [item[1], error], "summary": summary}
    for pair in [["Body", paths.body], ["Morphs", paths.morphs]]:
        var instance := MeshInstance3D.new()
        instance.name = pair[0]
        instance.mesh = load(pair[1])
        instance.skin = load(paths.skin)
        instance.skeleton = NodePath("../Skeleton")
        root.add_child(instance)
        instance.owner = root
    # Fallbacks: the accepted part meshes (or the transition mesh) on the same
    # skeleton, each on its frame mesh's bone; shown by a stepped visible track.
    for unit in units:
        if unit.fallback == "" and not unit.stretch_copy: continue
        var attachment := BoneAttachment3D.new()
        attachment.name = unit.id
        # On the channel's bone: the leaf bone is scaled to 0 while the copy shows.
        attachment.bone_name = skeleton.get_bone_name(final_bone[unit.channel])
        skeleton.add_child(attachment)
        attachment.owner = root
        for index in unit.items.size():
            var item: Dictionary = unit.items[index]
            var instance := MeshInstance3D.new()
            instance.name = "mesh_%d" % index
            instance.mesh = load("%s/meshes/%s.mesh.tres" % [directory, unit.transition.id]) if unit.transition != null else item.mesh
            for surface in item.materials.size(): instance.set_surface_override_material(surface, item.materials[surface])
            instance.transform = item.placement
            instance.layers = item.layers
            instance.cast_shadow = item.cast_shadow
            instance.visible = false
            instance.set_meta("fallback_reason", unit.fallback if unit.fallback != "" else "shown on keys where the channel stretches unevenly")
            attachment.add_child(instance)
            instance.owner = root
    # Sprites: the accepted sprite nodes on their channel's bone.
    var sprite_holders := {}
    for unit in units:
        for sprite in unit.sprites:
            if not sprite_holders.has(unit.channel):
                var holder := BoneAttachment3D.new()
                holder.name = "sprites_c%s" % unit.channel
                holder.bone_name = skeleton.get_bone_name(final_bone[unit.channel])
                skeleton.add_child(holder)
                holder.owner = root
                sprite_holders[unit.channel] = holder
            var copy := (sprite.node as Node3D).duplicate() as Node3D
            copy.name = sprite.name
            copy.transform = sprite.placement
            copy.visible = false
            copy.set_meta("unit", unit.id)
            (sprite_holders[unit.channel] as Node).add_child(copy)
            for node in [copy] + copy.find_children("*", "", true, false): node.owner = root
    summary["sprite_nodes"] = units.reduce(func(total, u): return total + u.sprites.size(), 0)
    var animation_player := AnimationPlayer.new()
    animation_player.name = "AnimationPlayer"
    animation_player.add_animation_library(&"skinned", load(paths.skinned))
    animation_player.add_animation_library(&"skinned_smooth", load(paths.skinned_smooth))
    root.add_child(animation_player)
    animation_player.owner = root
    var packed := PackedScene.new()
    packed.pack(root)
    var error := Lib.save_resource(packed, paths.scene)
    if error != OK: return {"error": "cannot save the scene (%d)" % error, "summary": summary}
    stabilize_node_ids(paths.scene)
    root.free()
    actor.queue_free()
    return {"rig": rig.key, "scene": paths.scene, "paths": paths, "summary": summary,
        "fallbacks": fallback_reasons, "parents": parent_of, "sheared_channels": sheared.keys(),
        "stretch": {"keys": keys_total, "stretched_keys": stretched_keys, "clips": stretch_clips, "rest_poses_stretched": rest_stretch}}

## Node unique_ids in order of appearance, so the same inputs write the same bytes.
static func stabilize_node_ids(resource_path: String) -> void:
    var text := FileAccess.get_file_as_string(resource_path)
    var pattern := RegEx.new()
    pattern.compile("unique_id=\\d+")
    var out := ""
    var at := 0
    var index := 0
    for found in pattern.search_all(text):
        index += 1
        out += text.substr(at, found.get_start() - at) + "unique_id=%d" % (100000 + index)
        at = found.get_end()
    out += text.substr(at)
    var file := FileAccess.open(resource_path, FileAccess.WRITE)
    file.store_string(out)
    file.close()

## How unevenly a pose stretches against the rest pose: the square root of
## the condition number of rest^-T C^T C rest^-1 (1 when only rigid motion and
## uniform scale separate them).
static func metric_anisotropy(pose: Transform3D, rest_pose: Transform3D) -> float:
    var relative := pose.basis * rest_pose.basis.inverse()
    if absf(relative.determinant()) < 0.000000000001: return 1.0  # collapsed: drawn as nothing either way
    var metric := relative.transposed() * relative
    var values: Vector3 = symmetric_eigen(metric)[1]
    var low := minf(absf(values.x), minf(absf(values.y), absf(values.z)))
    var high := maxf(absf(values.x), maxf(absf(values.y), absf(values.z)))
    return sqrt(high / maxf(low, 0.000000000001))

## One clip on the skeleton. Stepped: the faithful frames. Smooth: bone poses
## interpolate natively (position and stretch linear, rotation slerp) on the
## intervals the plan admits, which is the original's parent-relative blend;
## frame-mesh changes and their transition shapes keep the smooth clip's keys.
func build_clip(clip: Dictionary, rig: Dictionary, parent_of: Dictionary, sheared: Dictionary, units: Array, unit_of: Dictionary, tween: Variant, smooth: bool) -> Animation:
    var source: Animation = clip.animation
    var animation := Animation.new()
    animation.resource_name = source.resource_name
    animation.length = source.length
    animation.loop_mode = source.loop_mode
    for meta in ["source_fps", "source_frames", "source_state"]:
        if source.has_meta(meta): animation.set_meta(meta, source.get_meta(meta))
    var frames: int = clip.frames
    var times: PackedFloat64Array = clip.times
    var looped := source.loop_mode != Animation.LOOP_NONE
    var gates: Dictionary = rig.tween_gates.get(str(source.resource_name), {}) if smooth else {}
    for channel in clip.locals:
        var locals: Array = clip.locals[channel]
        var tweens := []
        for frame in frames:
            var flags: String = gates.get(channel, "")
            tweens.append(smooth and frame < flags.length() and flags[frame] == "1" and (frame + 1 < frames or looped))
        var key_times := times
        var derived := []
        derived.resize(frames)
        derived.fill(false)
        if smooth:
            # The verified per-part tween's curve: its keys (source frames and
            # curve sub-keys) for this channel and every bone ancestor, inside
            # the intervals this channel tweens; the local pose at each.
            var extra := {}
            var at: String = channel
            var shaped := false
            while at != "":
                shaped = shaped or sheared.has(at)
                for time in component_times(tween, at):
                    var frame := frame_of(times, time)
                    if tweens[frame] and not is_equal_approx(time, times[frame]): extra[time] = frame
                at = parent_of.get(at, "")
            # A shape bone's axes turn between keys, so the stretch of a channel
            # carried by one is also keyed at eighths of each tweened interval.
            if shaped:
                for frame in frames:
                    if not tweens[frame]: continue
                    var span: float = (times[frame + 1] - times[frame]) if frame + 1 < frames else (source.length - times[frame])
                    for k in range(1, SHAPE_STEPS): extra[times[frame] + span * float(k) / SHAPE_STEPS] = frame
            if not extra.is_empty():
                var merged := []
                var local_list := []
                var flags := []
                var derived_list := []
                for frame in frames:
                    merged.append(times[frame]); local_list.append(locals[frame]); flags.append(tweens[frame]); derived_list.append(false)
                for time in extra:
                    var local := composed_at(tween, channel, time)
                    if parent_of[channel] != "": local = composed_at(tween, parent_of[channel], time).affine_inverse() * local
                    merged.append(time); local_list.append(local); flags.append(true); derived_list.append(true)
                var order_index := range(merged.size())
                order_index.sort_custom(func(a, b): return merged[a] < merged[b])
                key_times = PackedFloat64Array(order_index.map(func(k): return merged[k]))
                locals = order_index.map(func(k): return local_list[k])
                tweens = order_index.map(func(k): return flags[k])
                derived = order_index.map(func(k): return derived_list[k])
        # In time order, so a sheared channel's stretch axes stay continuous.
        var poses := []
        var axes := Basis()
        for index in locals.size():
            # Source keys exactly; derived in-between keys may pick, within a
            # nearly equal stretch, the axes nearest the previous key's.
            var pose := decompose(locals[index], sheared.has(channel), axes, 0.001 if derived[index] else 0.00001)
            axes = pose.axes
            dropped_shear = maxf(dropped_shear, float(pose.dropped))
            poses.append(pose)
        var bone := "Skeleton:channel_%s" % channel
        add_pose_track(animation, Animation.TYPE_POSITION_3D, bone, key_times, poses.map(func(p): return p.position), tweens, smooth)
        add_pose_track(animation, Animation.TYPE_ROTATION_3D, bone, key_times, poses.map(func(p): return p.rotation), tweens, smooth)
        add_pose_track(animation, Animation.TYPE_SCALE_3D, bone, key_times, poses.map(func(p): return p.scale), tweens, smooth)
        if sheared.has(channel):
            add_pose_track(animation, Animation.TYPE_ROTATION_3D, bone + "_shape", key_times, poses.map(func(p): return p.shape), tweens, smooth)
    # Which frame mesh each channel shows: its leaf bone's scale, stepped.
    var tween_frames := []
    for frame in frames: tween_frames.append(smooth)
    for index in units.size():
        var unit: Dictionary = units[index]
        if not clip.shown.has(unit.channel): continue
        var values := []
        for frame in frames:
            var slot: int = clip.shown[unit.channel][frame]
            values.append(Vector3.ONE if slot >= 0 and unit_of.get("%s|%d" % [unit.channel, slot], -1) == index else Vector3.ZERO)
        for sprite in unit.sprites:
            var track := animation.add_track(Animation.TYPE_VALUE)
            animation.track_set_path(track, NodePath("Skeleton/sprites_c%s/%s:visible" % [unit.channel, sprite.name]))
            animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
            animation.value_track_set_update_mode(track, Animation.UPDATE_DISCRETE)
            for frame in frames:
                if frame == 0 or values[frame] != values[frame - 1]: animation.track_insert_key(track, times[frame], values[frame] == Vector3.ONE)
        if unit.items.is_empty(): continue
        # Keys (stepped) or intervals (tween) on which the channel stretches
        # unevenly show the separate copy instead of the merged geometry.
        var stretched: Array = clip.stretched.get(unit.channel, [])
        var merged_values := []
        var copy_values := []
        for frame in frames:
            var on_copy := false
            if unit.stretch_copy and not stretched.is_empty():
                on_copy = stretched[frame] or (smooth and tween_frames[frame] and stretched[(frame + 1) % frames])
            merged_values.append(values[frame] if not on_copy and unit.fallback == "" else Vector3.ZERO)
            copy_values.append(values[frame] == Vector3.ONE and (on_copy or unit.fallback != ""))
        if unit.fallback == "":
            add_pose_track(animation, Animation.TYPE_SCALE_3D, "Skeleton:%s" % unit.id, times, merged_values, [], false)
        if unit.fallback != "" or unit.stretch_copy:
            for item_index in unit.items.size():
                var track := animation.add_track(Animation.TYPE_VALUE)
                animation.track_set_path(track, NodePath("Skeleton/%s/mesh_%d:visible" % [unit.id, item_index]))
                animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
                animation.value_track_set_update_mode(track, Animation.UPDATE_DISCRETE)
                for frame in frames:
                    if frame == 0 or copy_values[frame] != copy_values[frame - 1]: animation.track_insert_key(track, times[frame], copy_values[frame])
    # Transition shapes: the smooth clip's own weight keys, on the merged mesh.
    if tween != null:
        var source_tween := tween as Animation
        for track in source_tween.get_track_count():
            if source_tween.track_get_type(track) != Animation.TYPE_BLEND_SHAPE: continue
            var path := str(source_tween.track_get_path(track))
            if not path.contains("/Tween/"): continue
            var channel := path.get_slice("/", 1).trim_prefix("channel_")
            var node := path.get_slice("/", 3).get_slice(":", 0)
            var shape := path.get_slice(":", 1)
            var unit_id := "c%s_%s" % [channel, node]
            var targets := ["Morphs:%s_%s" % [unit_id, shape]]
            for unit in units:
                if unit.id != unit_id: continue
                if unit.fallback != "": targets = ["Skeleton/%s/mesh_0:%s" % [unit_id, shape]]
                elif unit.stretch_copy: targets.append("Skeleton/%s/mesh_0:%s" % [unit_id, shape])
            for target in targets:
                var copy := animation.add_track(Animation.TYPE_BLEND_SHAPE)
                animation.track_set_path(copy, NodePath(target))
                animation.track_set_interpolation_type(copy, source_tween.track_get_interpolation_type(track))
                animation.track_set_interpolation_loop_wrap(copy, source_tween.track_get_interpolation_loop_wrap(track))
                for key in source_tween.track_get_key_count(track):
                    var index := animation.blend_shape_track_insert_key(copy, source_tween.track_get_key_time(track, key), source_tween.track_get_key_value(track, key))
                    animation.track_set_key_transition(copy, index, source_tween.track_get_key_transition(track, key))
    return animation

## Key times of a channel's transform in the per-part tween clip.
static func component_times(tween: Animation, channel: String) -> Array:
    var track := tween.find_track(NodePath("Channels/channel_%s:transform:origin" % channel), Animation.TYPE_VALUE)
    if track < 0: return []
    var out := []
    for key in tween.track_get_key_count(track): out.append(tween.track_get_key_time(track, key))
    return out

## The source frame whose interval holds `time`.
static func frame_of(times: PackedFloat64Array, time: float) -> int:
    var frame := 0
    while frame + 1 < times.size() and times[frame + 1] <= time + 0.0000001: frame += 1
    return frame

## A channel's composed pose at `time` in the per-part tween clip.
static func composed_at(tween: Animation, channel: String, time: float) -> Transform3D:
    var path := "Channels/channel_%s" % channel
    var origin := tween.find_track(NodePath(path + ":transform:origin"), Animation.TYPE_VALUE)
    if origin < 0:
        var track := tween.find_track(NodePath(path + ":transform"), Animation.TYPE_VALUE)
        return tween.value_track_interpolate(track, time) if track >= 0 else Transform3D()
    var columns := []
    for part in ["basis:x", "basis:y", "basis:z"]:
        columns.append(tween.value_track_interpolate(tween.find_track(NodePath("%s:transform:%s" % [path, part]), Animation.TYPE_VALUE), time))
    return Transform3D(Basis(columns[0], columns[1], columns[2]), tween.value_track_interpolate(origin, time))

## A bone pose track keyed at the source frames where the value changes;
## stepped (nearest), or linear with a hold (transition 0) on intervals not admitted.
func add_pose_track(animation: Animation, type: int, path: String, times: PackedFloat64Array, values: Array, tweens: Array, linear: bool) -> void:
    var track := animation.add_track(type)
    animation.track_set_path(track, NodePath(path))
    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR if linear else Animation.INTERPOLATION_NEAREST)
    var count := values.size()
    var wraps: bool = linear and count > 1 and bool(tweens[count - 1]) and values[0] != values[count - 1]
    for frame in count:
        var previous_same: bool = frame > 0 and values[frame - 1] == values[frame]
        var next_same: bool = (values[frame + 1] == values[frame]) if frame + 1 < count else not wraps
        if frame > 0 and previous_same and next_same: continue
        var index := animation.track_insert_key(track, times[frame], values[frame])
        if linear: animation.track_set_key_transition(track, index, 1.0 if tweens[frame] else 0.0)
    animation.track_set_interpolation_loop_wrap(track, wraps)

## Bone pose of a local transform: basis = R S (polar factor R, symmetric
## stretch S). A diagonal S is the bone's scale; otherwise S = U D U^T and the
## pose is (R U, D) with a child (U^T): exact, since R U D U^T = R S. Without
## a shape bone (`shape` false) the off-diagonal part is dropped and reported;
## U is chosen nearest `previous` so consecutive keys interpolate.
static func decompose(local: Transform3D, shape: bool, previous: Basis, degenerate := 0.00001) -> Dictionary:
    if absf(local.basis.determinant()) < 0.000000000001:
        # A collapsed key (a part scaled away): no rotation to recover.
        var columns := Vector3(local.basis.x.length(), local.basis.y.length(), local.basis.z.length())
        var turned := local.basis.orthonormalized() if columns.x > 0.0 and columns.y > 0.0 and columns.z > 0.0 else Basis()
        return {"position": local.origin, "rotation": turned.get_rotation_quaternion() if turned.determinant() > 0.5 else Quaternion(),
            "scale": columns, "shape": Quaternion(), "sheared": false, "degenerate": true, "axes": previous, "dropped": 0.0}
    var rotation := Lib.polar_rotation(local.basis)
    var stretch := rotation.transposed() * local.basis
    var off := maxf(absf(stretch.x.y), maxf(absf(stretch.x.z), absf(stretch.y.z)))
    off = maxf(off, maxf(absf(stretch.y.x), maxf(absf(stretch.z.x), absf(stretch.z.y))))
    var size := maxf(absf(stretch.x.x), maxf(absf(stretch.y.y), absf(stretch.z.z)))
    var sheared := off > SHEAR * maxf(size, 1.0)
    if not shape or not sheared:
        return {"position": local.origin, "rotation": rotation.get_rotation_quaternion(), "scale": Vector3(stretch.x.x, stretch.y.y, stretch.z.z),
            "shape": Quaternion(), "sheared": sheared, "axes": Basis(), "dropped": off if sheared else 0.0}
    var eigen := align_axes(symmetric_eigen(stretch), previous, degenerate)
    var axes: Basis = eigen[0]
    return {"position": local.origin, "rotation": (rotation * axes).get_rotation_quaternion(), "scale": eigen[1],
        "shape": axes.transposed().get_rotation_quaternion(), "sheared": true, "axes": axes, "dropped": 0.0}

## Eigen axes reordered and signed to lie nearest `reference` (a proper rotation).
static func align_axes(eigen: Array, reference: Basis, degenerate: float) -> Array:
    var axes: Basis = eigen[0]
    var values: Vector3 = eigen[1]
    var best := []
    var best_score := -INF
    for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]:
        var columns := []
        var score := 0.0
        for i in 3:
            var column: Vector3 = axes[order[i]]
            if column.dot(reference[i]) < 0.0: column = -column
            columns.append(column)
            score += column.dot(reference[i])
        var candidate := Basis(columns[0], columns[1], columns[2])
        if candidate.determinant() < 0.0:
            var weakest := 0
            for i in 3:
                if absf(columns[i].dot(reference[i])) < absf(columns[weakest].dot(reference[weakest])): weakest = i
            columns[weakest] = -columns[weakest]
            score -= 2.0 * absf(columns[weakest].dot(reference[weakest]))
        if score > best_score:
            best_score = score
            best = [Basis(columns[0], columns[1], columns[2]), Vector3(values[order[0]], values[order[1]], values[order[2]])]
    # Within a degenerate eigenspace (equal stretch along two or three axes) any
    # axes there are eigen axes: take the ones nearest the reference.
    var chosen: Basis = best[0]
    var stretch: Vector3 = best[1]
    var tolerance := degenerate * maxf(absf(stretch.x), maxf(absf(stretch.y), absf(stretch.z)))
    var equal := [absf(stretch.x - stretch.y) <= tolerance, absf(stretch.x - stretch.z) <= tolerance, absf(stretch.y - stretch.z) <= tolerance]
    if equal[0] and equal[1]:
        return [reference.orthonormalized(), stretch]
    for pair in [[0, 1, 0], [0, 2, 1], [1, 2, 2]]:
        if not equal[pair[2]]: continue
        var i: int = pair[0]
        var j: int = pair[1]
        var a: Vector3 = chosen[i]
        var b: Vector3 = chosen[j]
        var first: Vector3 = reference[i].dot(a) * a + reference[i].dot(b) * b
        if first.length() < 0.000001: continue
        first = first.normalized()
        var second := (b - first * first.dot(b)) if absf(first.dot(b)) < 0.999 else (a - first * first.dot(a))
        second = second.normalized()
        if second.dot(reference[j]) < 0.0: second = -second
        var columns := [chosen.x, chosen.y, chosen.z]
        columns[i] = first
        columns[j] = second
        var candidate := Basis(columns[0], columns[1], columns[2])
        if candidate.determinant() < 0.0:
            columns[j] = -second
            candidate = Basis(columns[0], columns[1], columns[2])
        chosen = candidate
    return [chosen, stretch]

## Eigenvectors (columns of a rotation nearest identity) and eigenvalues of a
## symmetric 3x3 basis, by cyclic Jacobi rotations.
static func symmetric_eigen(m: Basis) -> Array:
    var a := [[m.x.x, m.y.x, m.z.x], [m.x.y, m.y.y, m.z.y], [m.x.z, m.y.z, m.z.z]]
    var v := [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    for sweep in 50:
        var off := absf(a[0][1]) + absf(a[0][2]) + absf(a[1][2])
        if off < 0.0000000001: break
        for pq in [[0, 1], [0, 2], [1, 2]]:
            var p: int = pq[0]
            var q: int = pq[1]
            if absf(a[p][q]) < 0.0000000000001: continue
            var theta: float = (a[q][q] - a[p][p]) / (2.0 * a[p][q])
            var t: float = signf(theta) / (absf(theta) + sqrt(theta * theta + 1.0)) if theta != 0.0 else 1.0
            var c := 1.0 / sqrt(t * t + 1.0)
            var s := t * c
            for k in 3:
                var akp: float = a[k][p]
                var akq: float = a[k][q]
                a[k][p] = c * akp - s * akq
                a[k][q] = s * akp + c * akq
            for k in 3:
                var apk: float = a[p][k]
                var aqk: float = a[q][k]
                a[p][k] = c * apk - s * aqk
                a[q][k] = s * apk + c * aqk
            for k in 3:
                var vkp: float = v[k][p]
                var vkq: float = v[k][q]
                v[k][p] = c * vkp - s * vkq
                v[k][q] = s * vkp + c * vkq
    # Order and sign the eigenvectors so the rotation is nearest identity.
    var columns := []
    var values := []
    var taken := {}
    for axis in 3:
        var best := -1
        for k in 3:
            if taken.has(k): continue
            if best < 0 or absf(v[axis][k]) > absf(v[axis][best]): best = k
        taken[best] = true
        var column := Vector3(v[0][best], v[1][best], v[2][best])
        if column[axis] < 0.0: column = -column
        columns.append(column)
        values.append(a[best][best])
    var axes := Basis(columns[0], columns[1], columns[2])
    if axes.determinant() < 0.0: axes = Basis(columns[0], columns[1], -columns[2])
    return [axes, Vector3(values[0], values[1], values[2])]

## Transition shape `shape` of a base surface: frame mesh b's points, normals
## and tangents in the base's corner order (the plan's corner map).
func target_arrays(shape: Dictionary, surface: int) -> Array:
    var mesh := load(shape.mesh) as ArrayMesh
    var arrays := mesh.surface_get_arrays(surface)
    var corners: Array = shape.corner_map[surface].corners
    var positions := PackedVector3Array()
    var normals := PackedVector3Array()
    var tangents := PackedFloat32Array()
    var source_positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
    var source_tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
    for corner in corners:
        positions.append(source_positions[int(corner)])
        normals.append(source_normals[int(corner)])
        if not source_tangents.is_empty(): tangents.append_array(source_tangents.slice(int(corner) * 4, int(corner) * 4 + 4))
    return [positions, normals, tangents]

## Accumulates frame meshes into one surface per material, in bind space.
class MeshBuilder:
    var surfaces := {}       # material -> arrays being built
    var order := []          # materials in first-use order
    var units := {}          # unit id -> true
    var shape_names := []
    var shape_index := {}
    var ranges := []         # [unit id, material index, start, count]

    func add(unit: String, bind: int, material: Material, arrays: Array, placement: Transform3D, shapes: Array) -> void:
        units[unit] = true
        if not surfaces.has(material):
            surfaces[material] = {"vertex": PackedVector3Array(), "normal": PackedVector3Array(), "tangent": PackedFloat32Array(),
                "color": PackedColorArray(), "uv": PackedVector2Array(), "custom0": PackedFloat32Array(), "bones": PackedInt32Array(),
                "weights": PackedFloat32Array(), "shapes": {}}
            order.append(material)
        var target: Dictionary = surfaces[material]
        var start: int = target.vertex.size()
        var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
        var count := positions.size()
        var normal_basis := placement.basis.inverse().transposed()
        var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
        var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
        for index in count:
            target.vertex.append(placement * positions[index])
            target.normal.append((normal_basis * normals[index]).normalized())
            if tangents.is_empty(): target.tangent.append_array([1.0, 0.0, 0.0, 1.0])
            else:
                var tangent := (placement.basis * Vector3(tangents[index * 4], tangents[index * 4 + 1], tangents[index * 4 + 2])).normalized()
                target.tangent.append_array([tangent.x, tangent.y, tangent.z, tangents[index * 4 + 3]])
            target.bones.append_array([bind, 0, 0, 0])
            target.weights.append_array([1.0, 0.0, 0.0, 0.0])
        target.color.append_array(arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else _filled_colors(count))
        target.uv.append_array(arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array())
        var custom: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0] if arrays[Mesh.ARRAY_CUSTOM0] != null else PackedFloat32Array()
        if custom.is_empty(): custom.resize(count * 4)
        target.custom0.append_array(custom)
        ranges.append([unit, order.find(material), start, count])
        for shape in shapes:
            if not shape_index.has(shape.name):
                shape_index[shape.name] = shape_names.size()
                shape_names.append(shape.name)
            var moved := PackedVector3Array()
            var moved_normals := PackedVector3Array()
            var moved_tangents := PackedFloat32Array()
            for index in count:
                moved.append(placement * (shape.arrays[0] as PackedVector3Array)[index])
                moved_normals.append((normal_basis * (shape.arrays[1] as PackedVector3Array)[index]).normalized())
                if (shape.arrays[2] as PackedFloat32Array).is_empty(): moved_tangents.append_array([1.0, 0.0, 0.0, 1.0])
                else:
                    var t: PackedFloat32Array = shape.arrays[2]
                    var tangent := (placement.basis * Vector3(t[index * 4], t[index * 4 + 1], t[index * 4 + 2])).normalized()
                    moved_tangents.append_array([tangent.x, tangent.y, tangent.z, t[index * 4 + 3]])
            target.shapes[shape.name] = target.shapes.get(shape.name, []) + [[start, moved, moved_normals, moved_tangents]]

    func vertex_count() -> int:
        var total := 0
        for material in order: total += (surfaces[material].vertex as PackedVector3Array).size()
        return total

    func build() -> ArrayMesh:
        var mesh := ArrayMesh.new()
        mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
        for name in shape_names: mesh.add_blend_shape(name)
        var format := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
        for material in order:
            var source: Dictionary = surfaces[material]
            var arrays := []
            arrays.resize(Mesh.ARRAY_MAX)
            arrays[Mesh.ARRAY_VERTEX] = source.vertex
            arrays[Mesh.ARRAY_NORMAL] = source.normal
            arrays[Mesh.ARRAY_TANGENT] = source.tangent
            arrays[Mesh.ARRAY_COLOR] = source.color
            if (source.uv as PackedVector2Array).size() == (source.vertex as PackedVector3Array).size(): arrays[Mesh.ARRAY_TEX_UV] = source.uv
            arrays[Mesh.ARRAY_CUSTOM0] = source.custom0
            arrays[Mesh.ARRAY_BONES] = source.bones
            arrays[Mesh.ARRAY_WEIGHTS] = source.weights
            var blend := []
            for name in shape_names:
                var positions: PackedVector3Array = source.vertex.duplicate()
                var normals: PackedVector3Array = source.normal.duplicate()
                var tangents: PackedFloat32Array = source.tangent.duplicate()
                for part in source.shapes.get(name, []):
                    var start: int = part[0]
                    for index in (part[1] as PackedVector3Array).size():
                        positions[start + index] = part[1][index]
                        normals[start + index] = part[2][index]
                        for k in 4: tangents[(start + index) * 4 + k] = part[3][index * 4 + k]
                var shape_arrays := []
                shape_arrays.resize(Mesh.ARRAY_MAX)
                shape_arrays[Mesh.ARRAY_VERTEX] = positions
                shape_arrays[Mesh.ARRAY_NORMAL] = normals
                shape_arrays[Mesh.ARRAY_TANGENT] = tangents
                blend.append(shape_arrays)
            mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, blend, {}, format)
            mesh.surface_set_material(mesh.get_surface_count() - 1, material)
        mesh.set_meta("units", ranges)
        return mesh

    func _filled_colors(count: int) -> PackedColorArray:
        var colors := PackedColorArray()
        colors.resize(count)
        colors.fill(Color.WHITE)
        return colors
