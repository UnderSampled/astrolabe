extends SceneTree
## Continuity trace of one clip, for diagnosing a visible stutter: samples a
## panel's clip finely and records, per channel, what it draws (vertex centroid
## and extent in actor space, shown node, basis column lengths) and where
## render.gd's `--follow` camera would aim. Writes JSON only; renders nothing.
##
##   godot --headless --path <preview> --script res://spike/trace.gd -- \
##       --rig <key> --clip state_N [--mode smooth|classic|before] [--substeps 12] \
##       [--follow 22,23] [--before-library res://...] [--frames first:end] \
##       [--vertices 18,22] --out res://report/trace-<name>.json
## `--vertices` also records every drawn vertex of those channels (actor space).

const Lib := preload("res://spike/morph_lib.gd")

func _initialize() -> void:
    var code: int = await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := ""
    var clip := ""
    var mode := "smooth"
    var substeps := 12
    var follow := {}
    var before_library := ""
    var out := ""
    var first_frame := 0
    var end_frame := -1
    var vertex_channels := {}
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig": key = args[i + 1]; i += 1
            "--clip": clip = args[i + 1]; i += 1
            "--mode": mode = args[i + 1]; i += 1
            "--substeps": substeps = int(args[i + 1]); i += 1
            "--follow":
                for channel in args[i + 1].split(","): follow[channel] = true
                i += 1
            "--before-library": before_library = args[i + 1]; i += 1
            "--out": out = args[i + 1]; i += 1
            "--frames":
                first_frame = int(args[i + 1].get_slice(":", 0))
                end_frame = int(args[i + 1].get_slice(":", 1)); i += 1
            "--vertices":
                for channel in args[i + 1].split(","): vertex_channels[channel] = true
                i += 1
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if rig.is_empty() or clip.is_empty() or out.is_empty():
        push_error("trace: --rig, --clip and --out required")
        return 2
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var classic_path: String = rig.actors[0]
    var path := classic_path if mode == "classic" else "%s/actors/%s" % [directory, classic_path.get_file()]
    var actor := Lib.presentation_actor(load(path))
    actor.set("suppress_cues", true)
    get_root().add_child(actor)
    await process_frame
    actor.set_process(false)
    actor.set_physics_process(false)
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    if mode == "before": player.add_animation_library(&"before", load(before_library))
    var name := clip if mode == "classic" else "%s/%s" % [mode, clip]
    var animation := player.get_animation(StringName(name))
    var fps := float(animation.get_meta("source_fps", 0.0))
    var frames := int(animation.get_meta("source_frames", 1))
    var times := Lib.frame_times(frames, fps)
    Lib.reset_alternates(actor)
    player.play(StringName(name))
    var samples := []
    if end_frame < 0 or end_frame > frames: end_frame = frames
    for frame in range(first_frame, end_frame):
        for step in substeps:
            var time: float = minf(times[frame] + (float(step) / float(substeps)) / maxf(fps, 1.0), animation.length - 0.000001)
            player.seek(time, true, true)
            var channels := {}
            for drawn in Lib.drawn_instances(actor):
                var transform: Transform3D = drawn.transform
                var points := PackedVector3Array()
                for surface in drawn.surfaces:
                    for point in (surface.positions as PackedVector3Array): points.append(transform * point)
                if points.is_empty(): continue
                var sum := Vector3.ZERO
                for point in points: sum += point
                var centroid := sum / points.size()
                var extent := 0.0
                for point in points: extent = maxf(extent, point.distance_to(centroid))
                var entry: Dictionary = channels.get(drawn.channel, {"nodes": [], "points": PackedVector3Array()})
                entry.nodes.append(str((drawn.node as Node).name))
                entry.points.append_array(points)
                var local: Transform3D = (actor.get_node("Channels/channel_%s" % drawn.channel) as Node3D).transform
                var basis := local.basis
                entry["scale"] = [basis.x.length(), basis.y.length(), basis.z.length()]
                entry["transform"] = [basis.x.x, basis.x.y, basis.x.z, basis.y.x, basis.y.y, basis.y.z, basis.z.x, basis.z.y, basis.z.z, local.origin.x, local.origin.y, local.origin.z]
                entry["determinant"] = basis.determinant()
                channels[drawn.channel] = entry
            var record := {"time": time, "frame": frame, "step": step, "channels": {}}
            for channel in channels:
                var points: PackedVector3Array = channels[channel].points
                var sum := Vector3.ZERO
                for point in points: sum += point
                var centroid := sum / points.size()
                var extent := 0.0
                for point in points: extent = maxf(extent, point.distance_to(centroid))
                if vertex_channels.has(channel):
                    var flat := PackedFloat32Array()
                    for point in points: flat.append_array([point.x, point.y, point.z])
                    record["vertices_" + channel] = Array(flat)
                record.channels[channel] = {"nodes": channels[channel].nodes, "centroid": [centroid.x, centroid.y, centroid.z], "extent": extent,
                    "scale": channels[channel].scale, "transform": channels[channel].transform, "determinant": channels[channel].determinant, "points": points.size()}
            if not follow.is_empty():
                # render.gd's --follow aim (drawn vertices), and the mesh-AABB
                # aim it used before (kept here only to show the difference).
                var center := Lib.drawn_bounds(actor, follow).get_center()
                record["follow_center"] = [center.x, center.y, center.z]
                var box := AABB()
                var any := false
                for drawn in Lib.drawn_instances(actor, follow):
                    var part: AABB = drawn.transform * (drawn.node as MeshInstance3D).get_aabb()
                    box = part if not any else box.merge(part)
                    any = true
                center = box.get_center()
                record["follow_center_mesh_aabb"] = [center.x, center.y, center.z]
            samples.append(record)
    Lib.write_json(out, {"rig": key, "clip": clip, "mode": mode, "fps": fps, "frames": frames, "substeps": substeps, "samples": samples})
    print("trace %s %s %s: %d samples" % [key, name, mode, samples.size()])
    return 0
