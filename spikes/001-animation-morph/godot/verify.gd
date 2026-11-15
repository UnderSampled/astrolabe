extends SceneTree
## Parity check of the generated alternates against the accepted classic actor.
##
## For one rig it instantiates the classic actor scene and its generated
## inherited scene, plays the same clip on both and compares WHAT IS DRAWN:
## every triangle's actor-space corner positions, normals, UVs, colours, custom
## data, material, layers, transparency and shadow flag. Comparisons are made at
## every source frame and between frames, by direct seek and through the
## runtime's own `character.gd` advance.
##
##   godot --headless --path <preview> --script res://spike/verify.gd -- \
##       --rig <key> [--full-clips 4] [--advance-clips 3] [--out res://report/verify-<key>.json]
##
## Units: source units (the converter keeps source scale; Hype stands about
## 1.9 units tall). Positions and normals are 32-bit floats in both paths.

const Lib := preload("res://spike/morph_lib.gd")

func _initialize() -> void:
    var code := await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := ""
    var out := ""
    var full_clips := 4
    var advance_clips := 3
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig":
                key = args[i + 1]; i += 1
            "--out":
                out = args[i + 1]; i += 1
            "--full-clips":
                full_clips = int(args[i + 1]); i += 1
            "--advance-clips":
                advance_clips = int(args[i + 1]); i += 1
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if rig.is_empty():
        push_error("verify: unknown rig " + key)
        return 2
    if out.is_empty(): out = "res://report/verify-%s.json" % key
    var started := Time.get_ticks_msec()
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var classic_path: String = rig.actors[0]
    var alternate_path := "%s/actors/%s" % [directory, classic_path.get_file()]
    var classic := Lib.presentation_actor(load(classic_path))
    var alternate := Lib.presentation_actor(load(alternate_path))
    for actor in [classic, alternate]:
        actor.set_process(false)
        actor.set_physics_process(false)
        actor.set("suppress_cues", true)
        get_root().add_child(actor)
    await process_frame
    for actor in [classic, alternate]:
        actor.set_process(false)
        actor.set_physics_process(false)
    var bounds := actor_bounds(classic)
    var report := {
        "rig": key, "family": rig.family, "level": rig.level,
        "classic_scene": classic_path, "alternate_scene": alternate_path,
        "units": "source units, 32-bit float",
        "actor_bounds_size": var_to_str(bounds.size), "actor_bounds_diagonal": bounds.size.length(),
    }
    var player_a := classic.get_node("AnimationPlayer") as AnimationPlayer
    var player_b := alternate.get_node("AnimationPlayer") as AnimationPlayer
    var classic_library := player_a.get_animation_library(&"")
    var channels := {}
    for group in rig.groups:
        for channel in group.channels: channels[channel] = true
    var shape_maps := shape_corner_maps(rig)

    # 1. Structure: an alternate clip keeps every classic track it does not replace.
    report["structure"] = {}
    for mode in ["morph", "smooth"]:
        if not player_b.has_animation_library(StringName(mode)): continue
        report.structure[mode] = structure_check(classic_library, player_b.get_animation_library(StringName(mode)), channels, mode)

    # 2. Morph (stepped) parity on the converted channels: all clips, all frames,
    #    at the frame time, mid-frame and just before the next frame.
    var morph_library := player_b.get_animation_library(&"morph")
    var names := morph_library.get_animation_list()
    names.sort()
    var morph := {"clips": names.size(), "samples": 0, "mismatching_samples": 0, "triangles_compared": 0, "frames": 0,
        "vertices_paired": 0, "max_position_error": 0.0, "sum_squared_position_error": 0.0, "max_normal_error_degrees": 0.0,
        "uv_mismatches": 0, "material_mismatches": 0, "first_mismatches": []}
    var coverage := []
    for name in names:
        var animation := morph_library.get_animation(name)
        coverage.append([int(animation.get_meta("morph_covered_channel_frames", 0)), str(name)])
        var fps := float(animation.get_meta("source_fps", 0.0))
        var frames := int(animation.get_meta("source_frames", 1))
        var times := Lib.frame_times(frames, fps)
        player_a.play(name)
        player_b.play(StringName("morph/" + name))
        for frame in frames:
            morph.frames += 1
            var samples := [times[frame]]
            if fps > 0.0:
                samples.append(times[frame] + 0.5 / fps)
                var end: float = times[frame + 1] if frame + 1 < frames else animation.length
                samples.append(end - 0.00002)
            for sample in samples.size():
                var time: float = minf(samples[sample], animation.length - 0.000001) if fps > 0.0 else 0.0
                player_a.seek(time, true, true)
                player_b.seek(time, true, true)
                var keys_a := Lib.triangle_keys(classic, channels)
                var keys_b := Lib.triangle_keys(alternate, channels)
                morph.samples += 1
                morph.triangles_compared += keys_a.size()
                if keys_a != keys_b:
                    morph.mismatching_samples += 1
                    if morph.first_mismatches.size() < 5:
                        morph.first_mismatches.append({"clip": str(name), "frame": frame, "time": time, "classic_triangles": keys_a.size(), "alternate_triangles": keys_b.size()})
                if sample == 0: paired_errors(classic, alternate, channels, shape_maps, morph)
    morph["rms_position_error"] = sqrt(morph.sum_squared_position_error / maxf(1.0, float(morph.vertices_paired)))
    morph.erase("sum_squared_position_error")
    report["morph_stepped"] = morph

    # 3. The whole actor (every channel), on the clips with the most converted frames.
    coverage.sort_custom(func(a, b): return a[0] > b[0])
    var full := {"clips": [], "samples": 0, "mismatching_samples": 0, "triangles_compared": 0}
    for item in coverage.slice(0, full_clips):
        var name := StringName(item[1])
        var animation := morph_library.get_animation(name)
        var fps := float(animation.get_meta("source_fps", 0.0))
        var frames := int(animation.get_meta("source_frames", 1))
        var times := Lib.frame_times(frames, fps)
        player_a.play(name)
        player_b.play(StringName("morph/" + name))
        full.clips.append({"clip": str(name), "frames": frames, "fps": fps, "covered_channel_frames": item[0]})
        for frame in frames:
            for offset in [0.0, 0.5]:
                var time: float = minf(times[frame] + (offset / fps if fps > 0.0 else 0.0), animation.length - 0.000001) if fps > 0.0 else 0.0
                player_a.seek(time, true, true)
                player_b.seek(time, true, true)
                var keys_a := Lib.triangle_keys(classic)
                var keys_b := Lib.triangle_keys(alternate)
                full.samples += 1
                full.triangles_compared += keys_a.size()
                if keys_a != keys_b: full.mismatching_samples += 1
    report["morph_stepped_whole_actor"] = full

    # 4. The runtime's own advance: the alternate library is installed under the
    #    classic clip names (the build-time/remap deployment) and both actors are
    #    stepped by `character.gd` with the same irregular deltas.
    var merged := AnimationLibrary.new()
    for name in classic_library.get_animation_list():
        merged.add_animation(name, morph_library.get_animation(name) if morph_library.has_animation(name) else classic_library.get_animation(name))
    player_b.remove_animation_library(&"")
    player_b.add_animation_library(&"", merged)
    var runtime := {"clips": [], "steps": 0, "mismatching_steps": 0, "position_mismatches": 0, "frame_index_mismatches": 0}
    var random := RandomNumberGenerator.new()
    random.seed = 20261115
    for item in coverage.slice(0, advance_clips):
        var state := int(str(item[1]).trim_prefix("state_"))
        var animation := classic_library.get_animation(StringName(item[1]))
        if float(animation.get_meta("source_fps", 0.0)) <= 0.0: continue
        classic.call("select_state", state)
        alternate.call("select_state", state)
        var elapsed := 0.0
        var steps := 0
        while elapsed < animation.length * 2.5 and steps < 600:
            var delta: float = [1.0 / 60.0, 1.0 / 30.0, random.randf_range(0.001, 0.05)][steps % 3]
            classic.call("advance", delta)
            alternate.call("advance", delta)
            elapsed += delta
            steps += 1
            runtime.steps += 1
            if player_a.current_animation_position != player_b.current_animation_position: runtime.position_mismatches += 1
            if int(classic.get("frame_index")) != int(alternate.get("frame_index")): runtime.frame_index_mismatches += 1
            if Lib.triangle_keys(classic, channels) != Lib.triangle_keys(alternate, channels): runtime.mismatching_steps += 1
        runtime.clips.append({"clip": item[1], "steps": steps, "seconds": elapsed, "length": animation.length})
    report["morph_runtime_advance"] = runtime
    player_b.remove_animation_library(&"")
    player_b.add_animation_library(&"", classic_library)

    # 5. Smooth (opt-in): what it changes. At source frame times the pose of
    #    exact groups is the frame itself; close groups keep base UVs/topology.
    if player_b.has_animation_library(&"smooth"):
        report["smooth_opt_in"] = smooth_report(classic, alternate, player_a, player_b, channels, shape_maps, coverage.slice(0, maxi(full_clips, 6)))
    report["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
    Lib.write_json(out, report)
    print("verify %s: morph stepped %d samples over %d clips, %d mismatching; whole actor %d/%d mismatching; runtime advance %d/%d mismatching; max position error %s" % [
        key, morph.samples, morph.clips, morph.mismatching_samples, full.mismatching_samples, full.samples,
        runtime.mismatching_steps, runtime.steps, str(morph.max_position_error)])
    var failed: bool = morph.mismatching_samples > 0 or full.mismatching_samples > 0 or runtime.mismatching_steps > 0
    for mode in report.structure:
        if not report.structure[mode].problems.is_empty(): failed = true
    return 1 if failed else 0

func actor_bounds(actor: Node3D) -> AABB:
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    var names := player.get_animation_library(&"").get_animation_list()
    if not names.is_empty():
        player.play(names[0])
        player.seek(0.0, true, true)
    var bounds := AABB()
    var first := true
    for drawn in Lib.drawn_instances(actor):
        for surface in drawn.surfaces:
            for point in surface.positions:
                var p: Vector3 = drawn.transform * point
                if first:
                    bounds = AABB(p, Vector3.ZERO)
                    first = false
                else:
                    bounds = bounds.expand(p)
    return bounds

## group node id -> slot -> corner maps (base corner -> classic frame corner).
func shape_corner_maps(rig: Dictionary) -> Dictionary:
    var maps := {}
    for group in rig.groups:
        var id: String = group.get("same_as", group.id)
        if not maps.has(group.id): maps[group.id] = {}
        for slot in group.base.slots: maps[group.id][int(slot)] = null
        for shape in group.shapes:
            for slot in shape.slots: maps[group.id][int(slot)] = shape.corner_map
        if id != group.id: maps[id] = maps[group.id].merged(maps.get(id, {}))
    return maps

## Vertex-paired error between what the classic channel draws and what the
## alternate channel draws, through the original-index correspondence.
func paired_errors(classic: Node3D, alternate: Node3D, channels: Dictionary, shape_maps: Dictionary, totals: Dictionary) -> void:
    var by_channel := {}
    for drawn in Lib.drawn_instances(classic, channels):
        by_channel[drawn.channel] = drawn
    for drawn in Lib.drawn_instances(alternate, channels):
        var node := drawn.node as MeshInstance3D
        if not node.has_meta("morph_group"): continue
        var reference: Variant = by_channel.get(drawn.channel)
        if reference == null:
            totals.material_mismatches += 1
            continue
        var slot := int(str((reference.node as Node).get_parent().get_parent().name).trim_prefix("part_"))
        var maps: Dictionary = shape_maps.get(str(node.name), {})
        if not maps.has(slot):
            totals.material_mismatches += 1
            continue
        var corner_map: Variant = maps[slot]
        for surface in drawn.surfaces.size():
            var mine: Dictionary = drawn.surfaces[surface]
            var theirs: Dictionary = reference.surfaces[surface]
            if mine.material != theirs.material: totals.material_mismatches += 1
            for corner in mine.positions.size():
                var from: int = corner if corner_map == null else int(corner_map[surface].corners[corner])
                var a: Vector3 = drawn.transform * (mine.positions[corner] as Vector3)
                var b: Vector3 = reference.transform * (theirs.positions[from] as Vector3)
                var error := a.distance_to(b)
                totals.vertices_paired += 1
                totals.max_position_error = maxf(totals.max_position_error, error)
                totals.sum_squared_position_error += error * error
                if not mine.normals.is_empty():
                    var angle := rad_to_deg((drawn.transform.basis * (mine.normals[corner] as Vector3)).angle_to(reference.transform.basis * (theirs.normals[from] as Vector3)))
                    totals.max_normal_error_degrees = maxf(totals.max_normal_error_degrees, angle)
                if mine.uvs[corner] != theirs.uvs[from]: totals.uv_mismatches += 1

func structure_check(classic_library: AnimationLibrary, alternate_library: AnimationLibrary, channels: Dictionary, mode: String) -> Dictionary:
    var result := {"clips": 0, "classic_tracks_kept_identical": 0, "replaced_tracks": 0, "added_tracks": 0, "method_tracks_identical": 0, "problems": []}
    for name in alternate_library.get_animation_list():
        var classic := classic_library.get_animation(name)
        var alternate := alternate_library.get_animation(name)
        result.clips += 1
        if classic.length != alternate.length or classic.loop_mode != alternate.loop_mode or classic.step != alternate.step:
            result.problems.append("%s: length/loop/step differs" % name)
        var seen := {}
        for track in classic.get_track_count():
            var path := classic.track_get_path(track)
            var kind := classic.track_get_type(track)
            var text := str(path)
            var other := alternate.find_track(path, kind)
            var replaceable := false
            if text.ends_with(":active_part") and channels.has(text.get_slice(":", 0).trim_prefix("Channels/channel_")): replaceable = true
            if mode == "smooth" and text.ends_with(":transform") and text.begins_with("Channels/channel_"): replaceable = true
            if other < 0:
                if replaceable: result.replaced_tracks += 1
                else: result.problems.append("%s: classic track %s missing" % [name, text])
                continue
            seen[other] = true
            if same_track(classic, track, alternate, other):
                result.classic_tracks_kept_identical += 1
                if kind == Animation.TYPE_METHOD: result.method_tracks_identical += 1
            elif replaceable:
                result.replaced_tracks += 1
            else:
                result.problems.append("%s: classic track %s changed" % [name, text])
        result.added_tracks += alternate.get_track_count() - seen.size()
        if result.problems.size() > 20: break
    return result

func same_track(a: Animation, track_a: int, b: Animation, track_b: int) -> bool:
    if a.track_get_key_count(track_a) != b.track_get_key_count(track_b): return false
    if a.track_get_interpolation_type(track_a) != b.track_get_interpolation_type(track_b): return false
    for key in a.track_get_key_count(track_a):
        if a.track_get_key_time(track_a, key) != b.track_get_key_time(track_b, key): return false
        if var_to_str(a.track_get_key_value(track_a, key)) != var_to_str(b.track_get_key_value(track_b, key)): return false
    return true

func smooth_report(classic: Node3D, alternate: Node3D, player_a: AnimationPlayer, player_b: AnimationPlayer, channels: Dictionary, shape_maps: Dictionary, clips: Array) -> Dictionary:
    var library := player_b.get_animation_library(&"smooth")
    var at_frames := {"samples": 0, "vertices_paired": 0, "max_position_error": 0.0, "sum_squared_position_error": 0.0,
        "max_normal_error_degrees": 0.0, "uv_mismatches": 0, "material_mismatches": 0,
        "whole_actor_samples": 0, "whole_actor_identical_samples": 0, "max_channel_origin_error": 0.0, "max_channel_basis_error": 0.0}
    var between := {"samples": 0, "max_channel_origin_shift": 0.0, "max_vertex_shift": 0.0}
    var listed := []
    for item in clips:
        var name := StringName(item[1])
        if not library.has_animation(name): continue
        var animation := library.get_animation(name)
        var fps := float(animation.get_meta("source_fps", 0.0))
        var frames := int(animation.get_meta("source_frames", 1))
        if fps <= 0.0: continue
        var times := Lib.frame_times(frames, fps)
        listed.append(str(name))
        player_a.play(name)
        player_b.play(StringName("smooth/" + name))
        for frame in frames:
            player_a.seek(times[frame], true, true)
            player_b.seek(times[frame], true, true)
            at_frames.samples += 1
            paired_errors(classic, alternate, channels, shape_maps, at_frames)
            at_frames.whole_actor_samples += 1
            if Lib.triangle_keys(classic) == Lib.triangle_keys(alternate): at_frames.whole_actor_identical_samples += 1
            for channel in classic.get_node("Channels").get_children():
                var other := alternate.get_node("Channels").get_node(str(channel.name)) as Node3D
                at_frames.max_channel_origin_error = maxf(at_frames.max_channel_origin_error, (channel as Node3D).transform.origin.distance_to(other.transform.origin))
                for column in 3:
                    at_frames.max_channel_basis_error = maxf(at_frames.max_channel_basis_error, ((channel as Node3D).transform.basis[column] - other.transform.basis[column]).length())
            # Half way to the next frame: how far the tween is from the held pose.
            var middle: float = minf(times[frame] + 0.5 / fps, animation.length - 0.000001)
            player_a.seek(middle, true, true)
            player_b.seek(middle, true, true)
            between.samples += 1
            for channel in classic.get_node("Channels").get_children():
                var other := alternate.get_node("Channels").get_node(str(channel.name)) as Node3D
                between.max_channel_origin_shift = maxf(between.max_channel_origin_shift, (channel as Node3D).transform.origin.distance_to(other.transform.origin))
            var shift := {"vertices_paired": 0, "max_position_error": 0.0, "sum_squared_position_error": 0.0, "max_normal_error_degrees": 0.0, "uv_mismatches": 0, "material_mismatches": 0}
            paired_errors(classic, alternate, channels, shape_maps, shift)
            between.max_vertex_shift = maxf(between.max_vertex_shift, shift.max_position_error)
    at_frames["rms_position_error"] = sqrt(at_frames.sum_squared_position_error / maxf(1.0, float(at_frames.vertices_paired)))
    at_frames.erase("sum_squared_position_error")
    return {"clips": listed, "at_source_frame_times": at_frames, "half_way_between_frames": between,
        "note": "UV mismatches at frame times come from close groups, which keep the base frame's UVs and topology; they are the measured cost of the opt-in look, not a parity claim."}
