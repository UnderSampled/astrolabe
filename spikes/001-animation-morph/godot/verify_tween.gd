extends SceneTree
## Check of the OPT-IN tweened alternate ("smooth" library) against the
## accepted classic actor. Tweening is a look, so this is not a parity test of
## the in-between poses; it proves four narrower things:
##
##  A. At every source frame time the tweened clip is the source frame:
##     channel transforms equal, and what the converted channels draw is
##     identical (all clips); the whole actor on selected clips.
##  B. Between frames each channel is exactly what the alternate claims:
##     the component-wise blend of the two neighbouring source poses on an
##     admitted interval, and the held earlier pose on every other interval.
##     Mesh weights likewise: a blend only inside one compatible group on an
##     admitted interval, otherwise the earlier frame, stepped.
##  C. The loop boundary: the wrap interval tweens only where it is admitted
##     (self-looping state), and holds otherwise.
##  D. Playback identity: driven by `character.gd`'s own advance in lockstep
##     with the classic actor, clip position and source frame index never differ.
##
## The expectation is rebuilt here from the CLASSIC clip, the source-condition
## gates and the group plan, not read back from the generated keys.
##
##   godot --headless --path <preview> --script res://spike/verify_tween.gd -- --rig <key> [--vertex-clips 6]

const Lib := preload("res://spike/morph_lib.gd")
const ALPHAS := [0.25, 0.5, 0.75]
const TOLERANCE := 0.00001

func _initialize() -> void:
    var code := await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := ""
    var vertex_clips := 6
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig":
                key = args[i + 1]; i += 1
            "--vertex-clips":
                vertex_clips = int(args[i + 1]); i += 1
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if rig.is_empty():
        push_error("verify_tween: unknown rig " + key)
        return 2
    var started := Time.get_ticks_msec()
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var classic_path: String = rig.actors[0]
    var alternate_path := "%s/actors/%s" % [directory, classic_path.get_file()]
    var classic := Lib.presentation_actor(load(classic_path))
    var alternate := Lib.presentation_actor(load(alternate_path))
    for actor in [classic, alternate]:
        actor.set("suppress_cues", true)
        get_root().add_child(actor)
    await process_frame
    for actor in [classic, alternate]:
        actor.set_process(false)
        actor.set_physics_process(false)
    var player_a := classic.get_node("AnimationPlayer") as AnimationPlayer
    var player_b := alternate.get_node("AnimationPlayer") as AnimationPlayer
    var library := player_b.get_animation_library(&"smooth")
    var classic_library := player_a.get_animation_library(&"")

    # Exact groups per channel: slot -> [node name, shape index or -1].
    var plan := {}
    var morph_channels := {}
    var group_meshes := {}
    for group in rig.groups:
        if group.kind != "exact": continue
        group_meshes[group.id] = group
        for channel in group.channels:
            morph_channels[channel] = true
            if not plan.has(channel): plan[channel] = {}
            for slot in group.base.slots: plan[channel][int(slot)] = [group.id, -1]
            for index in (group.shapes as Array).size():
                for slot in group.shapes[index].slots: plan[channel][int(slot)] = [group.id, index]

    var names := library.get_animation_list()
    names.sort()
    var ranked := []
    for name in names:
        var animation := library.get_animation(name)
        ranked.append([int(animation.get_meta("tween_mesh_swaps_tweened", 0)), str(name)])
    ranked.sort_custom(func(a, b): return a[0] > b[0])
    var vertex_set := {}
    for item in ranked.slice(0, vertex_clips): vertex_set[item[1]] = true

    var at_frames := {"clips": names.size(), "frames": 0, "channel_transform_mismatches": 0, "converted_channel_draw_mismatches": 0,
        "whole_actor_frames": 0, "whole_actor_draw_mismatches": 0}
    var between := {"samples": 0, "channel_checks": 0, "tweened_channel_checks": 0, "held_channel_checks": 0,
        "max_transform_error": 0.0, "transform_mismatches": 0,
        "mesh_weight_checks": 0, "mesh_weight_mismatches": 0, "max_weight_error": 0.0,
        "mesh_tween_samples": 0, "mesh_stepped_samples": 0, "mesh_classic_fallback_samples": 0,
        "vertex_checks": 0, "max_vertex_error": 0.0}
    var wrap := {"clips_with_wrap_interval": 0, "wrap_tweened_channel_checks": 0, "wrap_held_channel_checks": 0, "wrap_mismatches": 0}
    var declared := {"mesh_swaps": 0, "mesh_swaps_tweened": 0, "mesh_swaps_stepped_incompatible_geometry": 0, "mesh_swaps_stepped_source_conditions": 0,
        "transform_intervals_tweened": 0, "transform_changes_held": 0}
    var first_problems := []
    var channel_nodes_a := classic.get_node("Channels").get_children()
    for name in names:
        var animation := library.get_animation(name)
        var source := classic_library.get_animation(name)
        for field in declared: declared[field] += int(animation.get_meta("tween_" + field, 0))
        var fps := float(source.get_meta("source_fps", 0.0))
        var frames := int(source.get_meta("source_frames", 1))
        if fps <= 0.0: continue
        var times := Lib.frame_times(frames, fps)
        var looped := source.loop_mode != Animation.LOOP_NONE
        var gates: Dictionary = rig.tween_gates.get(str(name), {})
        player_a.play(name)
        player_b.play(StringName("smooth/" + str(name)))
        # Reference poses from the classic clip at every source frame.
        var reference := []
        for frame in frames:
            player_a.seek(times[frame], true, true)
            var transforms := {}
            for node in channel_nodes_a:
                transforms[str(node.name).trim_prefix("channel_")] = (node as Node3D).transform
            var slots := {}
            for channel in morph_channels:
                var part := str(classic.get_node("Channels/channel_%s" % channel).get("active_part"))
                slots[channel] = int(part.trim_prefix("part_")) if part.begins_with("part_") else -1
            reference.append({"transforms": transforms, "slots": slots,
                "keys": Lib.triangle_keys(classic, morph_channels),
                "whole": Lib.triangle_keys(classic) if vertex_set.has(str(name)) else PackedStringArray()})
        # A. source frame times.
        for frame in frames:
            player_b.seek(times[frame], true, true)
            at_frames.frames += 1
            for channel in reference[frame].transforms:
                var node := alternate.get_node("Channels/channel_%s" % channel) as Node3D
                if node.transform != reference[frame].transforms[channel]:
                    at_frames.channel_transform_mismatches += 1
                    if first_problems.size() < 8: first_problems.append("A %s frame %d channel %s transform" % [name, frame, channel])
            if Lib.triangle_keys(alternate, morph_channels) != reference[frame].keys:
                at_frames.converted_channel_draw_mismatches += 1
                if first_problems.size() < 8: first_problems.append("A %s frame %d converted channels draw" % [name, frame])
            if vertex_set.has(str(name)):
                at_frames.whole_actor_frames += 1
                if Lib.triangle_keys(alternate) != reference[frame].whole: at_frames.whole_actor_draw_mismatches += 1
        # B and C. between frames, including the wrap interval of a looping clip.
        # Samples run forward from an exact key time: on a BACKWARD seek Godot
        # gives a discrete track the key after the target time (reverse-play
        # semantics), which is not how the runtime reaches these times.
        player_b.seek(0.0, true, true)
        if looped: wrap.clips_with_wrap_interval += 1
        for frame in frames:
            var last := frame + 1 == frames
            if last and not looped: continue
            var next := (frame + 1) % frames
            var start: float = times[frame]
            var span: float = (animation.length - start) if last else (times[next] - start)
            for alpha in ALPHAS:
                var time: float = start + span * alpha
                if time >= animation.length: continue
                player_b.seek(time, true, true)
                var position := player_b.current_animation_position
                var c: float = (position - start) / span
                between.samples += 1
                for channel in reference[frame].transforms:
                    var a: Transform3D = reference[frame].transforms[channel]
                    var b: Transform3D = reference[next].transforms[channel]
                    var admitted := gate(gates, channel, frame)
                    var expected := a
                    if admitted:
                        expected = Transform3D(Basis(a.basis.x.lerp(b.basis.x, c), a.basis.y.lerp(b.basis.y, c), a.basis.z.lerp(b.basis.z, c)), a.origin.lerp(b.origin, c))
                    var node := alternate.get_node("Channels/channel_%s" % channel) as Node3D
                    var error := transform_error(node.transform, expected)
                    between.channel_checks += 1
                    if admitted and a != b: between.tweened_channel_checks += 1
                    elif a != b: between.held_channel_checks += 1
                    between.max_transform_error = maxf(between.max_transform_error, error)
                    var bad := error > TOLERANCE
                    if bad:
                        between.transform_mismatches += 1
                        if first_problems.size() < 8: first_problems.append("B %s frame %d+%.2f channel %s transform error %s admitted %s" % [name, frame, alpha, channel, str(error), str(admitted)])
                    if last and a != b:
                        if admitted: wrap.wrap_tweened_channel_checks += 1
                        else: wrap.wrap_held_channel_checks += 1
                        if bad: wrap.wrap_mismatches += 1
                # Mesh weights on the converted channels.
                for channel in morph_channels:
                    var slot_a: int = reference[frame].slots[channel]
                    var slot_b: int = reference[next].slots[channel]
                    var entry_a: Variant = plan[channel].get(slot_a)
                    var entry_b: Variant = plan[channel].get(slot_b)
                    var channel_node := alternate.get_node("Channels/channel_%s" % channel)
                    if entry_a == null:
                        # Not a compatible frame: the classic anchor must still show it, stepped.
                        between.mesh_classic_fallback_samples += 1
                        var shown := str(channel_node.get("active_part"))
                        var want := ("part_%d" % slot_a) if slot_a >= 0 else ""
                        between.mesh_weight_checks += 1
                        if shown != want:
                            between.mesh_weight_mismatches += 1
                            if first_problems.size() < 8: first_problems.append("B %s frame %d channel %s classic fallback shows %s, expected %s" % [name, frame, channel, shown, want])
                        continue
                    var node := channel_node.get_node(str(entry_a[0])) as MeshInstance3D
                    var mesh := node.mesh as ArrayMesh
                    var tweened: bool = entry_b != null and entry_b[0] == entry_a[0] and gate(gates, channel, frame)
                    if tweened and slot_a != slot_b: between.mesh_tween_samples += 1
                    elif slot_a != slot_b: between.mesh_stepped_samples += 1
                    var worst := 0.0
                    for shape in mesh.get_blend_shape_count():
                        var expected := 1.0 if int(entry_a[1]) == shape else 0.0
                        if tweened:
                            var target := 1.0 if int(entry_b[1]) == shape else 0.0
                            expected = lerpf(expected, target, c)
                        worst = maxf(worst, absf(node.get_blend_shape_value(shape) - expected))
                    between.mesh_weight_checks += 1
                    between.max_weight_error = maxf(between.max_weight_error, worst)
                    if worst > TOLERANCE or not node.visible or str(channel_node.get("active_part")) != "":
                        between.mesh_weight_mismatches += 1
                        if first_problems.size() < 8: first_problems.append("B %s frame %d+%.2f channel %s weights error %s visible %s" % [name, frame, alpha, channel, str(worst), str(node.visible)])
                    # Drawn vertices against a blend of the two CLASSIC frame meshes.
                    if vertex_set.has(str(name)) and tweened and slot_a != slot_b and alpha == 0.5:
                        var group: Dictionary = group_meshes[entry_a[0]]
                        var drawn := Lib.drawn_surfaces(node)
                        for surface in drawn.size():
                            var from_a := frame_positions(rig, group, slot_a, surface)
                            var from_b := frame_positions(rig, group, slot_b, surface)
                            var positions: PackedVector3Array = drawn[surface].positions
                            for corner in positions.size():
                                var want: Vector3 = from_a[corner].lerp(from_b[corner], c)
                                between.max_vertex_error = maxf(between.max_vertex_error, positions[corner].distance_to(want))
                                between.vertex_checks += 1

    # D. playback identity through the runtime's own advance.
    var merged := AnimationLibrary.new()
    for name in classic_library.get_animation_list():
        merged.add_animation(name, library.get_animation(name) if library.has_animation(name) else classic_library.get_animation(name))
    player_b.remove_animation_library(&"")
    player_b.add_animation_library(&"", merged)
    var runtime := {"clips": [], "steps": 0, "position_mismatches": 0, "frame_index_mismatches": 0, "loop_wraps_crossed": 0}
    var random := RandomNumberGenerator.new()
    random.seed = 20261115
    for item in ranked.slice(0, 4):
        var state := int(str(item[1]).trim_prefix("state_"))
        var animation := classic_library.get_animation(StringName(item[1]))
        if float(animation.get_meta("source_fps", 0.0)) <= 0.0: continue
        classic.call("select_state", state)
        alternate.call("select_state", state)
        var elapsed := 0.0
        var steps := 0
        var previous := 0.0
        while elapsed < animation.length * 3.2 and steps < 900:
            var delta: float = [1.0 / 60.0, 1.0 / 30.0, random.randf_range(0.001, 0.05)][steps % 3]
            classic.call("advance", delta)
            alternate.call("advance", delta)
            elapsed += delta
            steps += 1
            runtime.steps += 1
            if player_a.current_animation_position < previous: runtime.loop_wraps_crossed += 1
            previous = player_a.current_animation_position
            if player_a.current_animation_position != player_b.current_animation_position: runtime.position_mismatches += 1
            if int(classic.get("frame_index")) != int(alternate.get("frame_index")): runtime.frame_index_mismatches += 1
        runtime.clips.append({"clip": item[1], "steps": steps, "seconds": elapsed, "length": animation.length})

    var report := {
        "rig": key, "family": rig.family, "level": rig.level, "classic_scene": classic_path, "alternate_scene": alternate_path,
        "units": "source units, 32-bit float; tolerance %s" % str(TOLERANCE),
        "A_source_frame_times": at_frames, "B_between_frames": between, "C_loop_boundary": wrap, "D_runtime_advance": runtime,
        "declared_by_generator": declared, "first_problems": first_problems,
        "seconds": (Time.get_ticks_msec() - started) / 1000.0,
    }
    Lib.write_json("res://report/verify-tween-%s.json" % key, report)
    var failed: bool = at_frames.channel_transform_mismatches > 0 or at_frames.converted_channel_draw_mismatches > 0 or at_frames.whole_actor_draw_mismatches > 0
    failed = failed or between.transform_mismatches > 0 or between.mesh_weight_mismatches > 0 or between.max_vertex_error > TOLERANCE * 10.0
    failed = failed or runtime.position_mismatches > 0 or runtime.frame_index_mismatches > 0
    print("verify_tween %s: A %d frames (%d transform, %d draw, %d/%d whole-actor mismatches); B %d samples, %d tweened and %d held channel checks, transform mismatches %d (max error %s), mesh tween %d / stepped %d / classic %d samples, weight mismatches %d, vertex max error %s over %d; C wrap tweened %d held %d mismatches %d; D %d steps, %d position, %d frame mismatches, %d wraps: %s" % [
        key, at_frames.frames, at_frames.channel_transform_mismatches, at_frames.converted_channel_draw_mismatches, at_frames.whole_actor_draw_mismatches, at_frames.whole_actor_frames,
        between.samples, between.tweened_channel_checks, between.held_channel_checks, between.transform_mismatches, str(between.max_transform_error),
        between.mesh_tween_samples, between.mesh_stepped_samples, between.mesh_classic_fallback_samples, between.mesh_weight_mismatches, str(between.max_vertex_error), between.vertex_checks,
        wrap.wrap_tweened_channel_checks, wrap.wrap_held_channel_checks, wrap.wrap_mismatches,
        runtime.steps, runtime.position_mismatches, runtime.frame_index_mismatches, runtime.loop_wraps_crossed, "FAILED" if failed else "ok"])
    return 1 if failed else 0

func gate(gates: Dictionary, channel: String, frame: int) -> bool:
    if not gates.has(channel): return false
    var flags: String = gates[channel]
    return frame < flags.length() and flags[frame] == "1"

func transform_error(a: Transform3D, b: Transform3D) -> float:
    var worst := (a.origin - b.origin).abs()
    var error := maxf(worst.x, maxf(worst.y, worst.z))
    for column in 3:
        var d := (a.basis[column] - b.basis[column]).abs()
        error = maxf(error, maxf(d.x, maxf(d.y, d.z)))
    return error

var _frame_cache := {}

## One classic frame mesh's positions, in the group's base corner order.
func frame_positions(rig: Dictionary, group: Dictionary, slot: int, surface: int) -> PackedVector3Array:
    var key := "%s|%d|%d" % [group.id, slot, surface]
    if _frame_cache.has(key): return _frame_cache[key]
    var mesh := load(rig.slots[str(slot)].mesh) as ArrayMesh
    var positions: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
    var corner_map: Variant = null
    for shape in group.shapes:
        if (shape.slots as Array).has(str(slot)): corner_map = shape.corner_map[surface].corners
    var out := PackedVector3Array()
    if corner_map == null:
        out = positions
    else:
        out.resize(positions.size())
        for corner in positions.size(): out[corner] = positions[int(corner_map[corner])]
    _frame_cache[key] = out
    return out
