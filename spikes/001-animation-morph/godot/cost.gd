extends SceneTree
## Resource cost of one actor scene, measured in a fresh process per variant.
##
##   --what classic     the accepted actor scene alone (what ships today)
##   --what alternate   the generated inherited scene: classic content plus the
##                      group nodes and both alternate libraries (the runtime
##                      toggle keeps everything loaded)
##   --what skinned     the merged skinned scene (skin.gd): skeleton, two merged
##                      meshes and its two libraries, without gameplay nodes
##
## Reports load and instantiate time, static memory and object counts, the CPU
## time of one AnimationPlayer advance per presentation mode and, when run with
## a display, what the renderer draws per frame. Software GL (llvmpipe) frame
## rates are not GPU numbers and are not reported.
##
##   godot [--headless] --path <preview> --script res://spike/cost.gd -- --rig <key> --what classic|alternate

const Lib := preload("res://spike/morph_lib.gd")

func _initialize() -> void:
    var code := await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key: String = args[args.find("--rig") + 1]
    var what: String = args[args.find("--what") + 1]
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var path: String = rig.actors[0] if what == "classic" else "%s/actors/%s" % [directory, str(rig.actors[0]).get_file()]
    if what == "skinned":
        for entry in Lib.read_json("res://report/skin.json").rigs:
            if entry.rig == key: path = entry.scene
    var report := {"rig": key, "family": rig.family, "what": what, "scene": path, "display": DisplayServer.get_name()}
    var memory_before := Performance.get_monitor(Performance.MEMORY_STATIC)
    var objects_before := Performance.get_monitor(Performance.OBJECT_COUNT)
    var resources_before := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
    var started := Time.get_ticks_usec()
    var packed := load(path) as PackedScene
    report["load_ms"] = (Time.get_ticks_usec() - started) / 1000.0
    started = Time.get_ticks_usec()
    var actor := Lib.presentation_actor(packed)
    report["instantiate_ms"] = (Time.get_ticks_usec() - started) / 1000.0
    actor.set("suppress_cues", true)
    get_root().add_child(actor)
    await process_frame
    actor.set_process(false)
    actor.set_physics_process(false)
    report["static_memory_bytes"] = Performance.get_monitor(Performance.MEMORY_STATIC) - memory_before
    report["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT) - objects_before
    report["resources"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT) - resources_before
    var nodes := 0
    var stack: Array[Node] = [actor]
    while not stack.is_empty():
        var node: Node = stack.pop_back()
        nodes += 1
        stack.append_array(node.get_children())
    report["nodes"] = nodes
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    # The clip with the most tweened mesh changes (same clip for both variants).
    var clip := ""
    var best := -1
    var tween_library := load(directory + "/smooth.animations.res") as AnimationLibrary if what == "alternate" else null
    var reference := tween_library if tween_library != null else ResourceLoader.load(directory + "/smooth.animations.res", "", ResourceLoader.CACHE_MODE_IGNORE) as AnimationLibrary
    for name in reference.get_animation_list():
        var score := int(reference.get_animation(name).get_meta("tween_mesh_changes_tweened", 0))
        if score > best and float(reference.get_animation(name).get_meta("source_fps", 0.0)) > 0.0:
            best = score
            clip = str(name)
    report["clip"] = clip
    var modes := {"classic": clip}
    if what == "alternate":
        for mode in ["morph", "smooth"]:
            if player.has_animation(StringName("%s/%s" % [mode, clip])): modes[mode] = "%s/%s" % [mode, clip]
    if what == "skinned": modes = {"skinned": "skinned/" + clip, "merged": "skinned_smooth/" + clip}
    var timings := {}
    for mode in modes:
        if actor.has_node("Channels"): Lib.reset_alternates(actor)
        player.play(StringName(modes[mode]))
        player.seek(0.0, true, true)
        for warm in 200: player.advance(1.0 / 60.0)
        started = Time.get_ticks_usec()
        for step in 4000: player.advance(1.0 / 60.0)
        timings[mode] = {"clip": modes[mode], "tracks": player.get_animation(StringName(modes[mode])).get_track_count(),
            "microseconds_per_advance": (Time.get_ticks_usec() - started) / 4000.0}
    report["animation_advance"] = timings
    if DisplayServer.get_name() != "headless":
        var environment := WorldEnvironment.new()
        environment.environment = Environment.new()
        environment.environment.background_mode = Environment.BG_COLOR
        get_root().add_child(environment)
        var camera := Camera3D.new()
        get_root().add_child(camera)
        camera.look_at_from_position(Vector3(4, 2, 5), Vector3(0, 1, 0), Vector3.UP)
        camera.far = 200.0
        camera.make_current()
        var drawn := {}
        for mode in modes:
            var length := player.get_animation(StringName(modes[mode])).length
            var samples := []
            if actor.has_node("Channels"): Lib.reset_alternates(actor)
            player.play(StringName(modes[mode]))
            for step in 8:
                player.seek(length * float(step) / 8.0, true, true)
                await process_frame
                await RenderingServer.frame_post_draw
                samples.append([
                    RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
                    RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
                    RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
            var totals := [0, 0, 0]
            for sample in samples:
                for index in 3: totals[index] += sample[index]
            drawn[mode] = {"mean_objects": totals[0] / 8.0, "mean_primitives": totals[1] / 8.0, "mean_draw_calls": totals[2] / 8.0}
        report["renderer"] = {"per_frame": drawn, "buffer_memory_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED),
            "video_memory_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED), "adapter": RenderingServer.get_video_adapter_name()}
    Lib.write_json("res://report/cost-%s-%s%s.json" % [key, what, "" if DisplayServer.get_name() == "headless" else "-rendered"], report)
    print("cost %s %s: load %.1f ms, instantiate %.1f ms, memory %d, nodes %d, advance %s" % [key, what, report.load_ms, report.instantiate_ms, report.static_memory_bytes, nodes, JSON.stringify(timings)])
    return 0
