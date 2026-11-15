extends SceneTree
## Is a user-owned override still APPLIED after a regeneration, not merely
## still on disk? Run in a fresh process after every regeneration.
##
## For one user scene it reports: the generator's compatibility verdict; whether
## the scene still inherits the (regenerated) generated scene; whether the user
## material is the active material of the group node; whether tween mode plays
## the user's clip and the user's edited key value is what the mesh receives;
## and, when rendered, the colour the user material produces on screen.
## An INCOMPATIBLE override is refused: the generated scene is used instead and
## the report says so.
##
##   godot [--headless] --path <preview> --script res://spike/override_effect.gd -- \
##       --scene res://overrides/animation-morph/crow/Corbeau_user.tscn --tag <name> [--shot <absolute png>]

const Lib := preload("res://spike/morph_lib.gd")

func _initialize() -> void:
    var code := await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var scene_path := ""
    var tag := "check"
    var shot := ""
    var i := 0
    while i < args.size():
        match args[i]:
            "--scene":
                scene_path = args[i + 1]; i += 1
            "--tag":
                tag = args[i + 1]; i += 1
            "--shot":
                shot = args[i + 1]; i += 1
        i += 1
    var status: Variant = Lib.read_json(Lib.OUT_ROOT + "/override-status.json")
    var lock: Dictionary = Lib.read_json("res://overrides/animation-morph/override.lock.json")
    var entry: Dictionary = lock.files[scene_path]
    var verdicts := {}
    var refused := false
    var reasons := []
    # The scene and every user file it carries must be compatible.
    for path in status.files:
        if path == scene_path or path.get_base_dir() == scene_path.get_base_dir():
            verdicts[path.get_file()] = status.files[path].status
            if status.files[path].status == "incompatible":
                refused = true
                reasons.append_array(status.files[path].problems)
    var report := {"tag": tag, "scene": scene_path, "generator_verdicts": verdicts, "refused": refused, "refusal_reasons": reasons,
        "base_scene": entry.base_scene, "user_bytes_unchanged": {}}
    for path in status.files:
        if path.get_base_dir() == scene_path.get_base_dir(): report.user_bytes_unchanged[path.get_file()] = status.files[path].bytes_unchanged
    var used_scene: String = entry.base_scene if refused else scene_path
    report["scene_used"] = used_scene
    var packed := load(used_scene) as PackedScene
    var actor := Lib.presentation_actor(packed)
    actor.set("suppress_cues", true)
    get_root().add_child(actor)
    await process_frame
    actor.set_process(false)
    actor.set_physics_process(false)
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    var applied := {}
    if not refused:
        var inherited := packed.get_state().get_node_instance(0)
        applied["inherits_generated_scene"] = inherited != null and inherited.resource_path == entry.base_scene
        var group_nodes := []
        for node in actor.get_node("Channels").find_children("*", "MeshInstance3D", true, false):
            if node.has_meta("morph_group"): group_nodes.append(str(actor.get_node("Channels").get_path_to(node)))
        applied["group_nodes_from_current_base"] = group_nodes
        for use in entry.node_uses:
            if (use.surfaces as Array).is_empty(): continue
            var node := actor.get_node(str(use.node).trim_prefix("./")) as MeshInstance3D
            var override := node.get_surface_override_material(0)
            var active := node.get_active_material(0) as StandardMaterial3D
            applied["user_material_is_override"] = override != null and override.resource_path.begins_with("res://overrides/")
            applied["active_material"] = active.resource_path
            applied["active_albedo_color"] = var_to_str(active.albedo_color)
            applied["generated_mesh_material_color"] = var_to_str((node.mesh.surface_get_material(0) as StandardMaterial3D).albedo_color)
        applied["user_library_attached"] = player.has_animation_library(&"user")
        if player.has_animation_library(&"user"):
            var library := player.get_animation_library(&"user")
            for clip_name in library.get_animation_list():
                var clip := library.get_animation(clip_name)
                var generated := player.get_animation(StringName("smooth/" + str(clip_name)))
                player.play(StringName("user/" + str(clip_name)))
                var peak := 0.0
                var generated_peak := 0.0
                var resolved := 0
                for track in clip.get_track_count():
                    if clip.track_get_type(track) != Animation.TYPE_BLEND_SHAPE: continue
                    var path := clip.track_get_path(track)
                    var node := actor.get_node_or_null(NodePath(str(path).get_slice(":", 0))) as MeshInstance3D
                    if node == null: continue
                    var shape := (node.mesh as ArrayMesh).get_blend_shape_count()
                    for index in (node.mesh as ArrayMesh).get_blend_shape_count():
                        if str((node.mesh as ArrayMesh).get_blend_shape_name(index)) == str(path).get_slice(":", 1): shape = index
                    if shape >= (node.mesh as ArrayMesh).get_blend_shape_count(): continue
                    resolved += 1
                    for key in clip.track_get_key_count(track):
                        player.seek(clip.track_get_key_time(track, key), true, true)
                        peak = maxf(peak, node.get_blend_shape_value(shape))
                    if generated != null:
                        var other := generated.find_track(path, Animation.TYPE_BLEND_SHAPE)
                        if other >= 0:
                            for key in generated.track_get_key_count(other):
                                generated_peak = maxf(generated_peak, float(generated.track_get_key_value(other, key)))
                applied["user_clip"] = {"clip": str(clip_name), "meta": str(clip.get_meta("user_edit", "")), "blend_tracks_resolved": resolved,
                    "peak_weight_received_by_mesh": peak, "generated_clip_peak_weight": generated_peak}
    report["applied"] = applied
    if DisplayServer.get_name() != "headless" and not shot.is_empty():
        report["render"] = await render(actor, player, shot)
    Lib.write_json("res://report/override-effect-%s.json" % tag, report)
    print("override effect %s: %s" % [tag, JSON.stringify(report)])
    return 0

func render(actor: Node3D, player: AnimationPlayer, shot: String) -> Dictionary:
    var environment := WorldEnvironment.new()
    environment.environment = Environment.new()
    environment.environment.background_mode = Environment.BG_COLOR
    environment.environment.background_color = Color(0.18, 0.2, 0.24)
    environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    environment.environment.ambient_light_color = Color(0.55, 0.55, 0.55)
    get_root().add_child(environment)
    var light := DirectionalLight3D.new()
    light.rotation = Vector3(-0.9, 0.6, 0.0)
    get_root().add_child(light)
    var names := player.get_animation_library(&"").get_animation_list()
    var clip := "state_0" if names.has(&"state_0") else str(names[0])
    if player.has_animation_library(&"user") and not player.get_animation_library(&"user").get_animation_list().is_empty():
        clip = str(player.get_animation_library(&"user").get_animation_list()[0])
    var target := clip
    for prefix in ["user/", "smooth/"]:
        if not target.contains("/") and player.has_animation(StringName(prefix + clip)): target = prefix + clip
    player.play(StringName(target))
    player.seek(0.0, true, true)
    var bounds := AABB()
    var first := true
    for drawn in Lib.drawn_instances(actor):
        var box: AABB = (drawn.node as MeshInstance3D).global_transform * (drawn.node as MeshInstance3D).get_aabb()
        bounds = box if first else bounds.merge(box)
        first = false
    var camera := Camera3D.new()
    get_root().add_child(camera)
    var radius := maxf(bounds.size.length() * 0.5, 0.05)
    camera.look_at_from_position(bounds.get_center() + Vector3(0.6, 0.3, 0.75).normalized() * radius * 2.4, bounds.get_center(), Vector3.UP)
    camera.near = 0.005
    camera.make_current()
    for wait in 3: await process_frame
    await RenderingServer.frame_post_draw
    var image := get_root().get_texture().get_image()
    DirAccess.make_dir_recursive_absolute(shot.get_base_dir())
    image.save_png(shot)
    # Mean colour of everything that is not background: a tinted head shifts it.
    var background := image.get_pixel(2, 2)
    var sum := Vector3.ZERO
    var count := 0
    for y in range(0, image.get_height(), 2):
        for x in range(0, image.get_width(), 2):
            var pixel := image.get_pixel(x, y)
            if pixel.is_equal_approx(background): continue
            sum += Vector3(pixel.r, pixel.g, pixel.b)
            count += 1
    return {"clip_played": target, "shot": shot, "drawn_samples": count, "mean_drawn_color": var_to_str(sum / maxf(1.0, float(count)))}
