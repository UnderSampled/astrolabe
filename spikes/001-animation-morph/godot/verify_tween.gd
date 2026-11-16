extends SceneTree
## Check of the OPT-IN tweened alternate ("smooth" library) against the
## accepted classic actor. Tweening is a look, so this is not a parity test of
## the in-between poses; it proves five narrower things:
##
##  A. At every source frame time the tweened clip IS the source frame:
##     channel transforms equal, and what the converted channels draw is
##     identical triangle for triangle (all clips); the whole actor on
##     selected clips. No frame mesh is altered to make it tween.
##  B. Between frames each channel is what the alternate claims: on every
##     other interval the held earlier pose exactly; on an admitted interval a
##     RIGID in-between, judged on the live pose relative to the source parent
##     (the frame's hierarchy table), not by replaying the generator's formula: the rotation stays on the shortest arc between the
##     two source rotations and advances with the clip fraction, basis columns
##     never shrink or grow beyond the two source poses, and the joint (local
##     translation) stays on the segment between the two source joints;
##     a mesh change a -> b moves the POINTS of frame mesh a toward frame mesh
##     b (weight = the fraction of the interval) only when the plan has that
##     transition shape and the interval is admitted, otherwise the earlier
##     frame stays, stepped. UVs and triangles are always those of mesh a.
##  C. The loop boundary: the wrap interval tweens only where it is admitted
##     (self-looping state), and holds otherwise.
##  D. Playback identity: driven by `character.gd`'s own advance in lockstep
##     with the classic actor, clip position and source frame index never differ.
##  E. Honest labelling: the counts each clip declares in its metadata (mesh
##     changes tweened, stepped, and why) equal what this check observed.
##
## The expectation is rebuilt here from the CLASSIC clip, the gates and the
## transition plan, not read back from the generated keys.
##
##   godot --headless --path <preview> --script res://spike/verify_tween.gd -- --rig <key> [--vertex-clips 6]

const Lib := preload("res://spike/morph_lib.gd")
const ALPHAS := [0.25, 0.5, 0.75]
const TOLERANCE := 0.00001
# Rigid in-between tolerances. The generator follows its curve within 0.5% of a
# column and 2 mm with straight sub-key segments; these leave margin for that.
const RIGID_COLUMN := 0.01        # relative column length outside the source poses' range
const RIGID_ARC_DEGREES := 1.0    # rotation off the shortest arc, or behind/ahead of the fraction
const RIGID_JOINT := 0.006        # metres off the screw motion between the source poses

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
    if not player_b.has_animation_library(&"smooth"):
        push_error("verify_tween: the alternate scene has no smooth library")
        return 1
    var library := player_b.get_animation_library(&"smooth")
    var classic_library := player_a.get_animation_library(&"")

    # The plan: channel -> slot -> {node, shapes: target slot -> index, entry}.
    var tween_nodes := {}
    var converted := {}
    for transition in rig.get("transitions", []):
        var targets := {}
        for index in (transition.shapes as Array).size():
            for slot in transition.shapes[index].slots: targets[int(slot)] = index
        for channel in transition.channels:
            converted[channel] = true
            if not tween_nodes.has(channel): tween_nodes[channel] = {}
            for slot in transition.base.slots:
                tween_nodes[channel][int(slot)] = {"id": str(transition.id), "targets": targets, "entry": transition}
    var exact_nodes := {}
    for group in rig.groups:
        for channel in group.channels:
            converted[channel] = true
            if not exact_nodes.has(channel): exact_nodes[channel] = []
            exact_nodes[channel].append(str(group.id))

    var names := library.get_animation_list()
    names.sort()
    var ranked := []
    for name in names:
        var animation := library.get_animation(name)
        ranked.append([int(animation.get_meta("tween_mesh_changes_tweened", 0)), str(name)])
    ranked.sort_custom(func(a, b): return a[0] > b[0])
    var vertex_set := {}
    for item in ranked.slice(0, vertex_clips): vertex_set[item[1]] = true

    var at_frames := {"clips": names.size(), "frames": 0, "channel_transform_mismatches": 0, "converted_channel_draw_mismatches": 0,
        "whole_actor_frames": 0, "whole_actor_draw_mismatches": 0}
    var between := {"samples": 0, "channel_checks": 0, "tweened_channel_checks": 0, "held_channel_checks": 0,
        "max_transform_error": 0.0, "transform_mismatches": 0,
        "rigid_checks": 0, "rigid_failures": 0, "relative_to_parent_checks": 0,
        "worst_column_ratio": 1.0, "worst_arc_excess_degrees": 0.0, "worst_fraction_error_degrees": 0.0, "worst_joint_error": 0.0,
        "componentwise_blend_worst_column_ratio": 1.0,
        "mesh_state_checks": 0, "mesh_state_mismatches": 0, "max_weight_error": 0.0,
        "vertex_checks": 0, "max_vertex_error": 0.0, "uv_checks": 0, "uv_mismatches": 0}
    var wrap := {"clips_with_wrap_interval": 0, "wrap_tweened_channel_checks": 0, "wrap_held_channel_checks": 0, "wrap_mismatches": 0,
        "wrap_mesh_changes_tweened": 0, "wrap_mesh_changes_stepped": 0}
    var observed := {"mesh_changes": 0, "mesh_changes_tweened": 0, "mesh_changes_stepped": 0}
    var observed_by_class := {}
    var stepped_reasons := {}
    var declared := {"mesh_changes": 0, "mesh_changes_tweened": 0, "mesh_changes_stepped": 0}
    var declaration_mismatches := 0
    var first_problems := []
    var channel_nodes_a := classic.get_node("Channels").get_children()
    # Mesh changes are accounted on EVERY channel, converted or not.
    var all_channels: Array[String] = []
    for node in channel_nodes_a: all_channels.append(str(node.name).trim_prefix("channel_"))
    for name in names:
        var animation := library.get_animation(name)
        var source := classic_library.get_animation(name)
        var fps := float(source.get_meta("source_fps", 0.0))
        var frames := int(source.get_meta("source_frames", 1))
        if fps <= 0.0: continue
        var times := Lib.frame_times(frames, fps)
        var looped := source.loop_mode != Animation.LOOP_NONE
        var gates: Dictionary = rig.tween_gates.get(str(name), {})
        var parents := {}
        for channel in rig.get("tween_parents", {}).get(str(name), {}):
            var list := PackedStringArray()
            for run in rig.tween_parents[str(name)][channel]:
                for count in int(run[1]): list.append(str(run[0]))
            parents[channel] = list
        Lib.reset_alternates(alternate)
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
            for channel in all_channels:
                var part := str(classic.get_node("Channels/channel_%s" % channel).get("active_part"))
                slots[channel] = int(part.trim_prefix("part_")) if part.begins_with("part_") else -1
            reference.append({"transforms": transforms, "slots": slots,
                "keys": Lib.triangle_keys(classic, converted),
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
            if Lib.triangle_keys(alternate, converted) != reference[frame].keys:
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
        var clip_observed := {"mesh_changes": 0, "mesh_changes_tweened": 0, "mesh_changes_stepped": 0}
        for frame in frames:
            var last := frame + 1 == frames
            if last and not looped: continue
            var next := (frame + 1) % frames
            var start: float = times[frame]
            var span: float = (animation.length - start) if last else (times[next] - start)
            # Re-based intervals (convert.gd rebase_plan) end at the declared
            # re-based pose; their children are judged against it. Surface
            # decals are blended against their carrier with a surface offset,
            # not as a screw from the source parent: counted, judged by the
            # independent surface/excursion probes instead.
            var rebased: Dictionary = animation.get_meta("tween_rebased", {})
            var decals: Dictionary = animation.get_meta("tween_carriers", {})
            var judged := reference
            var rebased_here := []
            for channel in rebased:
                if (rebased[channel] as Dictionary).has(frame): rebased_here.append(channel)
            if not rebased_here.is_empty():
                judged = reference.duplicate()
                var moved: Dictionary = (reference[next] as Dictionary).duplicate()
                var transforms: Dictionary = (reference[next].transforms as Dictionary).duplicate()
                for channel in rebased_here: transforms[channel] = rebased[channel][frame]
                moved["transforms"] = transforms
                judged[next] = moved
            # What this interval should do with each converted channel's mesh.
            var expected_mesh := {}
            for channel in all_channels:
                var slot_a: int = reference[frame].slots[channel]
                var slot_b: int = reference[next].slots[channel]
                var entry: Variant = tween_nodes.get(channel, {}).get(slot_a)
                var shape := -1
                var tweened := false
                if entry != null and slot_a != slot_b and entry.targets.has(slot_b) and gate(gates, channel, frame) and not rebased_here.has(channel):
                    shape = int(entry.targets[slot_b])
                    tweened = true
                expected_mesh[channel] = {"slot_a": slot_a, "slot_b": slot_b, "entry": entry, "shape": shape, "tweened": tweened}
                if slot_a != slot_b and slot_a >= 0 and slot_b >= 0:
                    var pair_class := str(rig.pair_classes.get("%d>%d" % [slot_a, slot_b], "unknown"))
                    clip_observed.mesh_changes += 1
                    if tweened:
                        clip_observed.mesh_changes_tweened += 1
                        observed_by_class[pair_class] = int(observed_by_class.get(pair_class, 0)) + 1
                        if last: wrap.wrap_mesh_changes_tweened += 1
                    else:
                        clip_observed.mesh_changes_stepped += 1
                        var reason := pair_class
                        if rebased_here.has(channel): reason = "re-based (set motion)"
                        elif entry != null and entry.targets.has(slot_b): reason = "transform interval not admitted (%s)" % gate_code(gates, channel, frame)
                        elif ["exact", "uv_step", "flip_step"].has(pair_class): reason = "transform interval not admitted (%s)" % gate_code(gates, channel, frame)
                        stepped_reasons[reason] = int(stepped_reasons.get(reason, 0)) + 1
                        if last: wrap.wrap_mesh_changes_stepped += 1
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
                    var node := alternate.get_node("Channels/channel_%s" % channel) as Node3D
                    between.channel_checks += 1
                    var bad := false
                    if admitted and a != b and (decals.get(channel, {}) as Dictionary).has(frame):
                        between["decal_interval_checks"] = int(between.get("decal_interval_checks", 0)) + 1
                    elif admitted and a != b:
                        between.tweened_channel_checks += 1
                        if rebased_here.has(channel): between["rebased_interval_checks"] = int(between.get("rebased_interval_checks", 0)) + 1
                        var parent := ""
                        var list: PackedStringArray = parents.get(channel, PackedStringArray())
                        if not list.is_empty() and list[frame] != "" and reference[frame].transforms.has(list[frame]):
                            var pa: Transform3D = reference[frame].transforms[list[frame]]
                            var pb: Transform3D = reference[next].transforms[list[frame]]
                            if pa == pb or gate(gates, list[frame], frame): parent = list[frame]
                        var problem := rigid_problem(alternate, judged, frame, next, channel, parent, node.transform, c, between)
                        bad = not problem.is_empty()
                        if bad:
                            between.rigid_failures += 1
                            if first_problems.size() < 8: first_problems.append("B %s frame %d+%.2f channel %s not rigid: %s" % [name, frame, alpha, channel, problem])
                    else:
                        if a != b: between.held_channel_checks += 1
                        var error := transform_error(node.transform, a)
                        between.max_transform_error = maxf(between.max_transform_error, error)
                        bad = error > TOLERANCE
                        if bad:
                            between.transform_mismatches += 1
                            if first_problems.size() < 8: first_problems.append("B %s frame %d+%.2f channel %s held transform error %s" % [name, frame, alpha, channel, str(error)])
                    if last and a != b:
                        if admitted: wrap.wrap_tweened_channel_checks += 1
                        else: wrap.wrap_held_channel_checks += 1
                        if bad: wrap.wrap_mismatches += 1
                # Mesh state of every channel.
                for channel in all_channels:
                    var want: Dictionary = expected_mesh[channel]
                    var channel_node := alternate.get_node("Channels/channel_%s" % channel)
                    var container := channel_node.get_node_or_null("Tween")
                    var problem := ""
                    between.mesh_state_checks += 1
                    for exact_id in exact_nodes.get(channel, []):
                        if (channel_node.get_node(exact_id) as Node3D).visible: problem = "stepped group node %s visible in a tweened clip" % exact_id
                    if want.entry == null:
                        # No transition mesh for this frame mesh here: the classic anchor shows it.
                        var shown := str(channel_node.get("active_part"))
                        var part: String = ("part_%d" % want.slot_a) if want.slot_a >= 0 else ""
                        if shown != part: problem = "classic part %s shown, expected %s" % [shown, part]
                        if container != null and str(container.get("shown")) != "": problem = "tween node %s shown over a classic frame" % str(container.get("shown"))
                    else:
                        if str(channel_node.get("active_part")) != "": problem = "classic part still shown under a tween node"
                        elif container == null or str(container.get("shown")) != str(want.entry.id): problem = "tween node %s not selected" % str(want.entry.id)
                        else:
                            var node := container.get_node(str(want.entry.id)) as MeshInstance3D
                            var mesh := node.mesh as ArrayMesh
                            if not node.visible: problem = "tween node hidden"
                            var worst := 0.0
                            for shape in mesh.get_blend_shape_count():
                                var expected_weight := c if shape == int(want.shape) else 0.0
                                worst = maxf(worst, absf(node.get_blend_shape_value(shape) - expected_weight))
                            between.max_weight_error = maxf(between.max_weight_error, worst)
                            if worst > TOLERANCE: problem = "weights differ by %s" % str(worst)
                            # Drawn vertices: frame mesh a's points moved the fraction c toward
                            # frame mesh b's; UVs stay those of frame mesh a.
                            if problem.is_empty() and vertex_set.has(str(name)) and alpha == 0.5:
                                var drawn := Lib.drawn_surfaces(node)
                                var own := load(rig.slots[str(want.slot_a)].mesh) as ArrayMesh
                                for surface in drawn.size():
                                    var from_a: PackedVector3Array = own.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
                                    var uv_a: PackedVector2Array = own.surface_get_arrays(surface)[Mesh.ARRAY_TEX_UV]
                                    var from_b := from_a
                                    if want.tweened: from_b = target_positions(rig, want.entry.entry, int(want.shape), surface)
                                    var positions: PackedVector3Array = drawn[surface].positions
                                    for corner in positions.size():
                                        var target: Vector3 = from_a[corner].lerp(from_b[corner], c) if want.tweened else from_a[corner]
                                        between.max_vertex_error = maxf(between.max_vertex_error, positions[corner].distance_to(target))
                                        between.vertex_checks += 1
                                    between.uv_checks += 1
                                    if drawn[surface].uvs != uv_a: between.uv_mismatches += 1
                    if not problem.is_empty():
                        between.mesh_state_mismatches += 1
                        if first_problems.size() < 8: first_problems.append("B %s frame %d+%.2f channel %s slot %d->%d: %s" % [name, frame, alpha, channel, want.slot_a, want.slot_b, problem])
        # E. what the clip says about itself.
        for field in clip_observed:
            observed[field] += clip_observed[field]
            declared[field] += int(animation.get_meta("tween_" + field, -1))
            if int(animation.get_meta("tween_" + field, -1)) != clip_observed[field]:
                declaration_mismatches += 1
                if first_problems.size() < 8: first_problems.append("E %s declares %s = %d, observed %d" % [name, field, int(animation.get_meta("tween_" + field, -1)), clip_observed[field]])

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
        "E_declared_by_generator": declared, "E_observed": observed, "E_declaration_mismatches": declaration_mismatches,
        "mesh_changes_tweened_by_class": observed_by_class, "mesh_changes_stepped_by_reason": stepped_reasons,
        "first_problems": first_problems,
        "seconds": (Time.get_ticks_msec() - started) / 1000.0,
    }
    Lib.write_json("res://report/verify-tween-%s.json" % key, report)
    var failed: bool = at_frames.channel_transform_mismatches > 0 or at_frames.converted_channel_draw_mismatches > 0 or at_frames.whole_actor_draw_mismatches > 0
    failed = failed or between.transform_mismatches > 0 or between.rigid_failures > 0 or between.mesh_state_mismatches > 0 or between.max_vertex_error > TOLERANCE * 10.0 or between.uv_mismatches > 0
    failed = failed or runtime.position_mismatches > 0 or runtime.frame_index_mismatches > 0 or declaration_mismatches > 0
    print("verify_tween %s: A %d frames (%d transform, %d draw, %d/%d whole-actor mismatches); B %d samples, %d tweened transform checks (%d rigid failures, %d relative to the parent; worst column ratio %.4f, arc excess %.3f deg, fraction error %.3f deg, joint %.4f m; component-wise blend would be %.3f) and %d held, %d mismatches (max error %s), %d mesh state checks, %d mismatches, vertex max error %s over %d, UV mismatches %d/%d; C wrap transforms tweened %d held %d mismatches %d, wrap mesh changes tweened %d stepped %d; D %d steps, %d position, %d frame mismatches, %d wraps; E mesh changes %d: tweened %d %s, stepped %d %s, declaration mismatches %d: %s" % [
        key, at_frames.frames, at_frames.channel_transform_mismatches, at_frames.converted_channel_draw_mismatches, at_frames.whole_actor_draw_mismatches, at_frames.whole_actor_frames,
        between.samples, between.tweened_channel_checks, between.rigid_failures, between.relative_to_parent_checks, between.worst_column_ratio, between.worst_arc_excess_degrees,
        between.worst_fraction_error_degrees, between.worst_joint_error, between.componentwise_blend_worst_column_ratio, between.held_channel_checks, between.transform_mismatches, str(between.max_transform_error),
        between.mesh_state_checks, between.mesh_state_mismatches, str(between.max_vertex_error), between.vertex_checks, between.uv_mismatches, between.uv_checks,
        wrap.wrap_tweened_channel_checks, wrap.wrap_held_channel_checks, wrap.wrap_mismatches, wrap.wrap_mesh_changes_tweened, wrap.wrap_mesh_changes_stepped,
        runtime.steps, runtime.position_mismatches, runtime.frame_index_mismatches, runtime.loop_wraps_crossed,
        observed.mesh_changes, observed.mesh_changes_tweened, JSON.stringify(observed_by_class), observed.mesh_changes_stepped, JSON.stringify(stepped_reasons), declaration_mismatches,
        "FAILED" if failed else "ok"])
    return 1 if failed else 0

func gate(gates: Dictionary, channel: String, frame: int) -> bool:
    return gate_code(gates, channel, frame) == "1"

func gate_code(gates: Dictionary, channel: String, frame: int) -> String:
    if not gates.has(channel): return "absent"
    var flags: String = gates[channel]
    return flags[frame] if frame < flags.length() else "absent"

## Why the live pose of a tweened channel at fraction c is not a rigid
## in-between of its two source poses ("" when it is). Measured relative to the
## source parent's LIVE pose, so a child is judged at its joint.
func rigid_problem(alternate: Node3D, reference: Array, frame: int, next: int, channel: String, parent: String, live: Transform3D, c: float, between: Dictionary) -> String:
    var a: Transform3D = reference[frame].transforms[channel]
    var b: Transform3D = reference[next].transforms[channel]
    between.rigid_checks += 1
    # What the earlier component-wise blend of the composed poses would draw.
    for column in 3:
        var blended: Vector3 = (a.basis[column] as Vector3).lerp(b.basis[column], c)
        var expected_length := lerpf((a.basis[column] as Vector3).length(), (b.basis[column] as Vector3).length(), c)
        between.componentwise_blend_worst_column_ratio = minf(between.componentwise_blend_worst_column_ratio, blended.length() / maxf(expected_length, 0.000001))
    if parent != "":
        between.relative_to_parent_checks += 1
        var parent_live := (alternate.get_node("Channels/channel_%s" % parent) as Node3D).transform
        a = (reference[frame].transforms[parent] as Transform3D).affine_inverse() * a
        b = (reference[next].transforms[parent] as Transform3D).affine_inverse() * b
        live = parent_live.affine_inverse() * live
    var problem := ""
    for column in 3:
        var low := minf((a.basis[column] as Vector3).length(), (b.basis[column] as Vector3).length())
        var high := maxf((a.basis[column] as Vector3).length(), (b.basis[column] as Vector3).length())
        var length := (live.basis[column] as Vector3).length()
        var ratio := minf(length / maxf(low, 0.000001), 1.0) if length < low else maxf(length / maxf(high, 0.000001), 1.0)
        if absf(ratio - 1.0) > absf(between.worst_column_ratio - 1.0): between.worst_column_ratio = ratio
        if absf(ratio - 1.0) > RIGID_COLUMN: problem = "basis column %d length %s outside %s..%s" % [column, str(length), str(low), str(high)]
    var qa := closest_rotation(a.basis)
    var qb := closest_rotation(b.basis)
    var q := closest_rotation(live.basis)
    var total := rad_to_deg(qa.angle_to(qb))
    var to_live := rad_to_deg(qa.angle_to(q))
    var excess := to_live + rad_to_deg(q.angle_to(qb)) - total
    between.worst_arc_excess_degrees = maxf(between.worst_arc_excess_degrees, excess)
    if excess > RIGID_ARC_DEGREES: problem = "rotation %.2f deg off the shortest arc" % excess
    var lag := absf(to_live - total * c)
    between.worst_fraction_error_degrees = maxf(between.worst_fraction_error_degrees, lag)
    if lag > RIGID_ARC_DEGREES: problem = "rotation %.2f of %.2f deg at fraction %.2f" % [to_live, total, c]
    # The rigid motion so far must be part of one screw (Chasles): the motion
    # from a to the live pose commutes with the whole motion from a to b, and
    # slides along that screw's axis by fraction c of the whole slide. Judged
    # on points around the joint, on the rigid frames (stretch factored out).
    var ra := Transform3D(Basis(qa), a.origin)
    var whole := Transform3D(Basis(qb), b.origin) * ra.affine_inverse()
    var part := Transform3D(Basis(q), live.origin) * ra.affine_inverse()
    var joint := 0.0
    for offset in [Vector3.ZERO, Vector3(0.1, 0, 0), Vector3(0, 0.1, 0), Vector3(0, 0, 0.1)]:
        var p: Vector3 = a.origin + offset
        joint = maxf(joint, (whole * (part * p)).distance_to(part * (whole * p)))
    var whole_q := Quaternion(whole.basis.orthonormalized())
    if absf(whole_q.get_angle()) > 0.001:
        var axis := whole_q.get_axis().normalized()
        joint = maxf(joint, absf(axis.dot(part.origin) - c * axis.dot(whole.origin)))
    else:
        joint = maxf(joint, live.origin.distance_to(a.origin.lerp(b.origin, c)))
    between.worst_joint_error = maxf(between.worst_joint_error, joint)
    if joint > RIGID_JOINT: problem = "joint %s m off the screw between the source poses" % str(joint)
    return problem

## The rotation nearest a basis (its polar factor), via the dominant
## eigenvector of Horn's 4x4 matrix. The source stores a pose as rotation times
## a symmetric stretch, so this is the source rotation even for a squashed or
## sheared key, which Basis.get_rotation_quaternion() (Gram-Schmidt) misreads
## as turning.
static func closest_rotation(basis: Basis) -> Quaternion:
    var m := basis
    if m.determinant() < 0.0: m = Basis(-m.x, -m.y, -m.z)
    # Columns of the basis are the images of the unit axes: Horn's N for the
    # rotation best mapping the unit axes onto them.
    var s := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    for axis in 3:
        var image: Vector3 = m[axis]
        for row in 3: s[axis][row] = image[row]
    var n := [
        [s[0][0] + s[1][1] + s[2][2], s[1][2] - s[2][1], s[2][0] - s[0][2], s[0][1] - s[1][0]],
        [s[1][2] - s[2][1], s[0][0] - s[1][1] - s[2][2], s[0][1] + s[1][0], s[2][0] + s[0][2]],
        [s[2][0] - s[0][2], s[0][1] + s[1][0], -s[0][0] + s[1][1] - s[2][2], s[1][2] + s[2][1]],
        [s[0][1] - s[1][0], s[2][0] + s[0][2], s[1][2] + s[2][1], -s[0][0] - s[1][1] + s[2][2]]]
    var shift := 0.0
    for row in 4:
        for column in 4: shift += absf(n[row][column])
    # Start from the column of N + shift (positive semi-definite) with the
    # largest diagonal, which cannot be orthogonal to the dominant eigenvector
    # the way a fixed start is for a half turn (w = 0).
    var start := 0
    for k in 4:
        if n[k][k] > n[start][start]: start = k
    var v := [0.0, 0.0, 0.0, 0.0]
    var norm := 0.0
    for row in 4:
        v[row] = n[row][start] + (shift if row == start else 0.0)
        norm += v[row] * v[row]
    for row in 4: v[row] /= sqrt(norm)
    for iteration in 400:
        var w := [0.0, 0.0, 0.0, 0.0]
        for row in 4:
            for column in 4: w[row] += (n[row][column] + (shift if row == column else 0.0)) * v[column]
        var length := sqrt(w[0] * w[0] + w[1] * w[1] + w[2] * w[2] + w[3] * w[3])
        var change := 0.0
        for k in 4:
            change += absf(w[k] / length - v[k])
            v[k] = w[k] / length
        if change < 0.0000000001: break
    return Quaternion(v[1], v[2], v[3], v[0]).normalized()

func transform_error(a: Transform3D, b: Transform3D) -> float:
    var worst := (a.origin - b.origin).abs()
    var error := maxf(worst.x, maxf(worst.y, worst.z))
    for column in 3:
        var d := (a.basis[column] - b.basis[column]).abs()
        error = maxf(error, maxf(d.x, maxf(d.y, d.z)))
    return error

var _target_cache := {}

## Frame mesh b's positions in frame mesh a's corner order, taken from the
## CLASSIC mesh of b through the plan's corner map.
func target_positions(rig: Dictionary, transition: Dictionary, shape: int, surface: int) -> PackedVector3Array:
    var key := "%s|%d|%d" % [transition.id, shape, surface]
    if _target_cache.has(key): return _target_cache[key]
    var entry: Dictionary = transition.shapes[shape]
    var mesh := load(entry.mesh) as ArrayMesh
    var positions: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
    var corner_map: Array = entry.corner_map[surface].corners
    var out := PackedVector3Array()
    out.resize(corner_map.size())
    for corner in corner_map.size(): out[corner] = positions[int(corner_map[corner])]
    _target_cache[key] = out
    return out
