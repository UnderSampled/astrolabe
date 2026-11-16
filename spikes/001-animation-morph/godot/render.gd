extends SceneTree
## Rendered comparison: the accepted classic actor, its stepped morph alternate
## and the opt-in smooth alternate, drawn at the SAME clip time, camera and
## light. Writes composite frames for a video and measures classic-vs-morph
## pixel differences on the individual viewport images.
##
## No original-engine recording is involved; this is native Godot only.
##
##   xvfb-run godot --path <preview> --script res://spike/render.gd -- \
##       --rig <key> [--clip state_N] [--substeps 4] [--size 384] [--yaw 0.7] [--frames first:end] --out <absolute dir>

const Lib := preload("res://spike/morph_lib.gd")
var MODES := ["classic", "morph", "smooth"]

func _initialize() -> void:
    var code := await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := ""
    var clip := ""
    var substeps := 4
    var size := 384
    var yaw := 0.7
    var pitch := 0.25
    var out := ""
    var loops := 1
    var dump_frames := {}
    var settle := 1
    var unshaded := false
    var write_frames := true
    var focus := "actor"
    var zoom := 1.0
    # A panel named "before" plays this earlier tween library on the current
    # scene (it only needs the exact-group nodes), for before/after comparisons.
    var before_library := ""
    # Keep the camera on the focused channels as the tweened panel draws them
    # (one shared camera pose per sample, so every panel is seen the same way).
    # It aims at the drawn vertices: a mesh's own AABB is fixed per mesh, so
    # aiming at it jumps whenever another transition mesh is shown.
    var follow := false
    # Diagnosis only: `--follow-aim mesh-aabb` aims as the reported videos did,
    # at the merged mesh AABBs, to reproduce that capture.
    var follow_aim := "drawn"
    # `--label panel=text` replaces a panel's caption.
    var captions := {}
    # `--frames first:end` renders only those source frames, and a fixed
    # camera frames only them (a close-up of one phase of a long clip).
    var first_frame := 0
    var end_frame := -1
    # `--difference a,b` adds a panel at the right that marks where panels a
    # and b draw different pixels (analysis of the two renders, not a render).
    var difference_of: Array = []
    # Diagnosis only (in memory, nothing saved): "base" drops the union bounds
    # of the morph meshes, "sorted" also pins every mesh instance's sort offset.
    var experiment_bounds := ""
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig":
                key = args[i + 1]; i += 1
            "--clip":
                clip = args[i + 1]; i += 1
            "--substeps":
                substeps = int(args[i + 1]); i += 1
            "--size":
                size = int(args[i + 1]); i += 1
            "--yaw":
                yaw = float(args[i + 1]); i += 1
            "--pitch":
                pitch = float(args[i + 1]); i += 1
            "--loops":
                loops = int(args[i + 1]); i += 1
            "--out":
                out = args[i + 1]; i += 1
            "--panels":
                MODES = Array(args[i + 1].split(",")); i += 1
            "--focus":
                focus = args[i + 1]; i += 1
            "--zoom":
                zoom = float(args[i + 1]); i += 1
            "--follow": follow = true
            "--follow-aim":
                follow_aim = args[i + 1]; i += 1
            "--label":
                captions[args[i + 1].get_slice("=", 0)] = args[i + 1].get_slice("=", 1); i += 1
            "--frames":
                first_frame = int(args[i + 1].get_slice(":", 0))
                end_frame = int(args[i + 1].get_slice(":", 1)); i += 1
            "--difference":
                difference_of = Array(args[i + 1].split(",")); i += 1
            "--before-library":
                before_library = args[i + 1]; i += 1
            "--unshaded": unshaded = true
            "--experiment-bounds":
                experiment_bounds = args[i + 1]; i += 1
            "--no-frames": write_frames = false
            "--settle":
                settle = int(args[i + 1]); i += 1
            "--dump-frame":
                dump_frames[int(args[i + 1])] = true; i += 1
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if rig.is_empty() or out.is_empty():
        push_error("render: --rig and --out required")
        return 2
    DirAccess.make_dir_recursive_absolute(out)
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var classic_path: String = rig.actors[0]
    var alternate_path := "%s/actors/%s" % [directory, classic_path.get_file()]

    var window := get_root()
    var columns := MODES.size() + (1 if difference_of.size() == 2 else 0)
    window.size = Vector2i(size * columns, size + 28)
    var background := ColorRect.new()
    background.color = Color(0.08, 0.08, 0.1)
    background.size = Vector2(size * columns, size + 28)
    window.add_child(background)
    var views := {}
    var actors := {}
    var players := {}
    for index in MODES.size():
        var mode: String = MODES[index]
        var viewport := SubViewport.new()
        viewport.size = Vector2i(size, size)
        viewport.own_world_3d = true
        viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
        viewport.msaa_3d = Viewport.MSAA_DISABLED
        # Control pass: texture and geometry only, no lighting from normals.
        if unshaded: viewport.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
        window.add_child(viewport)
        var environment := WorldEnvironment.new()
        environment.environment = Environment.new()
        environment.environment.background_mode = Environment.BG_COLOR
        environment.environment.background_color = Color(0.18, 0.2, 0.24)
        environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
        environment.environment.ambient_light_color = Color(0.55, 0.55, 0.55)
        viewport.add_child(environment)
        var light := DirectionalLight3D.new()
        light.rotation = Vector3(-0.9, 0.6, 0.0)
        light.light_energy = 1.0
        viewport.add_child(light)
        var source := classic_path if mode == "classic" else alternate_path
        if mode == "skinned" or mode == "merged": source = skinned_scene(key)
        var actor := Lib.presentation_actor(load(source))
        actor.set_process(false)
        actor.set_physics_process(false)
        actor.set("suppress_cues", true)
        viewport.add_child(actor)
        var rect := TextureRect.new()
        rect.texture = viewport.get_texture()
        rect.position = Vector2(size * index, 28)
        window.add_child(rect)
        var label := Label.new()
        label.position = Vector2(size * index + 8, 4)
        label.text = {"classic": "original frames, stepped (default)", "morph": "morph targets, stepped keys", "smooth": "tweened between source frames (opt-in)",
            "before": "tweened, first design (exact groups only)",
            "skinned": "merged skinned asset, original frames", "merged": "merged skinned asset, tweened"}[mode]
        if captions.has(mode): label.text = captions[mode]
        if mode == "before":
            (actor.get_node("AnimationPlayer") as AnimationPlayer).add_animation_library(&"before", load(before_library))
        label.add_theme_font_size_override("font_size", 13)
        window.add_child(label)
        views[mode] = viewport
        actors[mode] = actor
        players[mode] = actor.get_node("AnimationPlayer")
        # The merged scene's player would advance on its own between a seek and
        # its capture; the accepted actors' players are driven by character.gd.
        if mode == "skinned" or mode == "merged":
            (players[mode] as AnimationPlayer).callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
    if difference_of.size() == 2:
        var shader := Shader.new()
        shader.code = "shader_type canvas_item;\nuniform sampler2D first : filter_nearest;\nuniform sampler2D second : filter_nearest;\nvoid fragment() {\n\tvec3 a = texture(first, UV).rgb;\n\tvec3 b = texture(second, UV).rgb;\n\tfloat delta = max(max(abs(a.r - b.r), abs(a.g - b.g)), abs(a.b - b.b));\n\tfloat grey = dot(b, vec3(0.299, 0.587, 0.114)) * 0.45;\n\tCOLOR = vec4(mix(vec3(grey), vec3(1.0, 0.35, 0.1), clamp(delta * 8.0, 0.0, 1.0)), 1.0);\n}\n"
        var marker := ShaderMaterial.new()
        marker.shader = shader
        marker.set_shader_parameter("first", (views[difference_of[0]] as SubViewport).get_texture())
        marker.set_shader_parameter("second", (views[difference_of[1]] as SubViewport).get_texture())
        var marked := ColorRect.new()
        marked.position = Vector2(size * MODES.size(), 28)
        marked.size = Vector2(size, size)
        marked.material = marker
        window.add_child(marked)
        var caption := Label.new()
        caption.position = Vector2(size * MODES.size() + 8, 4)
        caption.text = "orange: where the two panels draw differently"
        caption.add_theme_font_size_override("font_size", 13)
        window.add_child(caption)
    if not experiment_bounds.is_empty():
        for mode in MODES:
            for node in (actors[mode] as Node).get_node("Channels").find_children("*", "MeshInstance3D", true, false):
                var instance := node as MeshInstance3D
                if instance.has_meta("morph_group") and instance.mesh != null: (instance.mesh as ArrayMesh).custom_aabb = AABB()
    await process_frame
    # Frames elapse between a seek and its capture. The runtime's own per-frame
    # advance must not move the pose in between, so it is switched off after
    # `_ready` (which is where the actor turns its processing on).
    for mode in MODES:
        (actors[mode] as Node).set_process(false)
        (actors[mode] as Node).set_physics_process(false)

    if clip.is_empty():
        var best := -1
        var library := load(alternate_path.get_base_dir().get_base_dir() + "/smooth.animations.res") as AnimationLibrary
        for name in library.get_animation_list():
            var animation := library.get_animation(name)
            var swaps := int(animation.get_meta("tween_mesh_changes_tweened", 0))
            if float(animation.get_meta("source_fps", 0.0)) > 0.0 and swaps > best:
                best = swaps
                clip = str(name)
    var classic_animation := (players.classic as AnimationPlayer).get_animation(StringName(clip))
    var fps := float(classic_animation.get_meta("source_fps", 0.0))
    var frames := int(classic_animation.get_meta("source_frames", 1))
    var times := Lib.frame_times(frames, fps)
    if end_frame < 0 or end_frame > frames: end_frame = frames
    var span := range(first_frame, end_frame)
    var names := {"classic": clip, "morph": clip, "smooth": clip, "before": clip}
    names["skinned"] = "skinned/" + clip
    names["merged"] = "skinned_smooth/" + clip
    for mode in ["morph", "smooth", "before"]:
        if MODES.has(mode):
            names[mode] = "%s/%s" % [mode, clip] if (players[mode] as AnimationPlayer).has_animation(StringName("%s/%s" % [mode, clip])) else clip
    for mode in MODES:
        if (actors[mode] as Node).has_node("Channels"): Lib.reset_alternates(actors[mode])
        (players[mode] as AnimationPlayer).play(StringName(names[mode]))

    # Frame the actor over the whole clip with one fixed camera per view.
    # `--focus morph` frames only the channels that have morph groups.
    var only := {}
    if focus == "morph":
        for group in rig.groups + rig.get("transitions", []):
            for channel in group.channels: only[channel] = true
    elif focus.begins_with("channels:"):
        for channel in focus.trim_prefix("channels:").split(","): only[channel] = true
    var bounds := AABB()
    var first := true
    for frame in span:
        (players.classic as AnimationPlayer).seek(times[frame], true, true)
        var box := Lib.drawn_bounds(actors.classic, only)
        if box.size == Vector3.ZERO and box.position == Vector3.ZERO: continue
        bounds = box if first else bounds.merge(box)
        first = false
    (players.classic as AnimationPlayer).seek(0.0, true, true)
    var center := bounds.get_center()
    var radius := maxf(bounds.size.length() * 0.5, 0.05) / zoom
    var cameras := {}
    var counter := Label.new()
    counter.position = Vector2(8, size + 6)
    counter.add_theme_font_size_override("font_size", 13)
    window.add_child(counter)
    var direction := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
    if follow:
        # A fixed view size that holds the focused parts at every frame.
        var widest := 0.05
        for frame in span:
            (players.classic as AnimationPlayer).seek(times[frame], true, true)
            widest = maxf(widest, Lib.drawn_bounds(actors.classic, only).size.length() * 0.5)
        (players.classic as AnimationPlayer).seek(0.0, true, true)
        radius = widest / zoom
    for mode in MODES:
        var camera := Camera3D.new()
        camera.projection = Camera3D.PROJECTION_ORTHOGONAL
        camera.size = radius * 2.1
        camera.near = 0.01
        camera.far = radius * 20.0
        (views[mode] as SubViewport).add_child(camera)
        camera.look_at_from_position(center + direction * radius * 5.0, center, Vector3.UP)
        camera.make_current()
        cameras[mode] = camera

    var pair_stats := []
    # As encoded by run.sh (60 fps): playback speed relative to the game.
    var speed := 60.0 / (float(substeps) * maxf(fps, 1.0))
    var speed_note := "" if is_equal_approx(speed, 1.0) else ("   %s (native samples, %d per source frame, 60 fps)" % ["QUARTER SPEED, 4x slower" if is_equal_approx(speed, 0.25) else "%.2gx speed" % speed, substeps])
    var report := {
        "rig": key, "family": rig.family, "clip": clip, "fps": fps, "frames": frames, "substeps": substeps, "size": size,
        "classic_scene": classic_path, "alternate_scene": alternate_path, "clips_played": names,
        "renderer": RenderingServer.get_video_adapter_name(), "frames_written": 0, "shading": "unshaded (debug draw)" if unshaded else "lit, per-vertex",
        "at_source_frames": {"compared": 0, "identical": 0, "max_channel_difference": 0.0, "max_differing_pixels": 0},
        "between_frames": {"compared": 0, "identical": 0, "max_channel_difference": 0.0, "max_differing_pixels": 0},
        "smooth_vs_classic_at_source_frames": {"compared": 0, "identical": 0, "max_channel_difference": 0.0, "max_differing_pixels": 0},
        "per_frame": [],
    }
    var index := 0
    for loop in loops:
        for frame in span:
            for step in substeps:
                var time: float = minf(times[frame] + (float(step) / float(substeps)) / maxf(fps, 1.0), classic_animation.length - 0.000001)
                for mode in MODES:
                    (players[mode] as AnimationPlayer).seek(time, true, true)
                counter.text = "%s  source frame %d + %d/%d%s" % [clip, frame, step, substeps, speed_note]
                if follow:
                    var box := Lib.drawn_bounds(actors[MODES[MODES.size() - 1]], only) if follow_aim == "drawn" else mesh_bounds(actors[MODES[MODES.size() - 1]], only)
                    if box.size != Vector3.ZERO:
                        for mode in MODES:
                            (cameras[mode] as Camera3D).look_at_from_position(box.get_center() + direction * radius * 5.0, box.get_center(), Vector3.UP)
                for wait in settle:
                    await process_frame
                    await RenderingServer.frame_post_draw
                if loop == 0 and MODES.has("classic") and MODES.has("morph") and MODES.has("smooth"):
                    var classic_image := (views.classic as SubViewport).get_texture().get_image()
                    var morph_image := (views.morph as SubViewport).get_texture().get_image()
                    var difference := image_difference(classic_image, morph_image)
                    var bucket: Dictionary = report.at_source_frames if step == 0 else report.between_frames
                    accumulate(bucket, difference)
                    if dump_frames.has(frame) and step == 0:
                        classic_image.save_png("%s/dump_%02d_classic.png" % [out, frame])
                        morph_image.save_png("%s/dump_%02d_morph.png" % [out, frame])
                        (views.smooth as SubViewport).get_texture().get_image().save_png("%s/dump_%02d_smooth.png" % [out, frame])
                        difference_image(classic_image, morph_image).save_png("%s/dump_%02d_classic_vs_morph.png" % [out, frame])
                        print("dump frame ", frame, " ", difference, " box ", difference_box(classic_image, morph_image))
                        for drawn in Lib.drawn_instances(actors.morph):
                            var node := drawn.node as MeshInstance3D
                            if node.has_meta("morph_group"):
                                var weights := []
                                for shape in (node.mesh as ArrayMesh).get_blend_shape_count(): weights.append(node.get_blend_shape_value(shape))
                                print("   morph node ", node.name, " channel ", drawn.channel, " weights ", weights, " keys equal ", Lib.triangle_keys(actors.classic) == Lib.triangle_keys(actors.morph))
                        for drawn in Lib.drawn_instances(actors.classic, {"2": true}): print("   classic shows ", (drawn.node as Node).get_parent().get_parent().name)
                    if step == 0:
                        var smooth_image := (views.smooth as SubViewport).get_texture().get_image()
                        var smooth_difference := image_difference(classic_image, smooth_image)
                        accumulate(report.smooth_vs_classic_at_source_frames, smooth_difference)
                        report.per_frame.append({"frame": frame, "morph_differing_pixels": difference.differing_pixels, "smooth_differing_pixels": smooth_difference.differing_pixels, "drawn_pixels": difference.drawn_pixels})
                if difference_of.size() == 2 and loop == 0:
                    # Rendered regression: pixels the two panels draw differently.
                    var first_image := (views[difference_of[0]] as SubViewport).get_texture().get_image()
                    var second_image := (views[difference_of[1]] as SubViewport).get_texture().get_image()
                    var counts := differing_pixels(first_image, second_image, [0.0, 8.0 / 255.0, 32.0 / 255.0])
                    pair_stats.append({"frame": frame, "step": step, "any": counts[0], "over_8": counts[1], "over_32": counts[2]})
                if write_frames:
                    var composite := window.get_texture().get_image()
                    composite.save_png("%s/frame_%04d.png" % [out, index])
                index += 1
    report.frames_written = index
    if difference_of.size() == 2:
        var worst := {"any": 0, "over_8": 0, "over_32": 0}
        for item in pair_stats:
            for field in worst: worst[field] = maxi(worst[field], item[field])
        var file := FileAccess.open(out + "-difference.json", FileAccess.WRITE)
        file.store_string(JSON.stringify({"rig": key, "clip": clip, "panels": difference_of, "unshaded": unshaded, "samples": pair_stats.size(), "worst": worst, "per_sample": pair_stats}, " "))
        file.close()
        print("render difference %s %s %s: %d samples, worst differing pixels %s" % [key, clip, ",".join(difference_of), pair_stats.size(), JSON.stringify(worst)])
    report["experiment_bounds"] = experiment_bounds
    if MODES == ["classic", "morph", "smooth"]: Lib.write_json("res://report/render-%s-%s%s%s.json" % [key, clip, "-unshaded" if unshaded else "", "-experiment-" + experiment_bounds if not experiment_bounds.is_empty() else ""], report)
    print("render %s %s: %d frames, classic-vs-morph at source frames %d/%d identical (max diff %s), between frames %d/%d identical; smooth identical at %d/%d source frames" % [
        key, clip, index, report.at_source_frames.identical, report.at_source_frames.compared, str(report.at_source_frames.max_channel_difference),
        report.between_frames.identical, report.between_frames.compared,
        report.smooth_vs_classic_at_source_frames.identical, report.smooth_vs_classic_at_source_frames.compared])
    return 0

## The consolidated scene skin.gd wrote for a rig.
func skinned_scene(key: String) -> String:
    for entry in Lib.read_json("res://report/skin.json").rigs:
        if entry.rig == key: return entry.scene
    push_error("render: no skinned scene for " + key)
    return ""

## The merged AABBs of the meshes the channels show (the earlier --follow aim).
func mesh_bounds(actor: Node3D, only: Dictionary) -> AABB:
    var box := AABB()
    var any := false
    for drawn in Lib.drawn_instances(actor, only):
        var part: AABB = drawn.transform * (drawn.node as MeshInstance3D).get_aabb()
        box = part if not any else box.merge(part)
        any = true
    return box

## Frame-to-frame mesh swaps of the clip that the morph alternate takes over.
func covered_swaps(animation: Animation, rig: Dictionary) -> int:
    var total := 0
    for track in animation.get_track_count():
        if animation.track_get_type(track) != Animation.TYPE_BLEND_SHAPE: continue
        total += maxi(0, animation.track_get_key_count(track) - 1)
    return total

func accumulate(bucket: Dictionary, difference: Dictionary) -> void:
    bucket.compared += 1
    if difference.differing_pixels == 0: bucket.identical += 1
    bucket.max_channel_difference = maxf(bucket.max_channel_difference, difference.max_channel_difference)
    bucket.max_differing_pixels = maxi(bucket.max_differing_pixels, difference.differing_pixels)

func image_difference(a: Image, b: Image) -> Dictionary:
    var data_a := a.get_data()
    var data_b := b.get_data()
    var differing := 0
    var worst := 0
    var drawn := 0
    var stride := data_a.size() / (a.get_width() * a.get_height())
    var background := [data_a[0], data_a[1], data_a[2]]
    for pixel in a.get_width() * a.get_height():
        var offset := pixel * stride
        var delta := 0
        for channel in 3:
            delta = maxi(delta, absi(int(data_a[offset + channel]) - int(data_b[offset + channel])))
        if delta > 0:
            differing += 1
            worst = maxi(worst, delta)
        if data_a[offset] != background[0] or data_a[offset + 1] != background[1] or data_a[offset + 2] != background[2]: drawn += 1
    return {"differing_pixels": differing, "max_channel_difference": float(worst) / 255.0, "drawn_pixels": drawn}

## Pixels whose largest channel difference exceeds each threshold.
func differing_pixels(a: Image, b: Image, thresholds: Array) -> Array:
    var data_a := a.get_data()
    var data_b := b.get_data()
    var stride := data_a.size() / (a.get_width() * a.get_height())
    var counts := []
    for t in thresholds: counts.append(0)
    for pixel in a.get_width() * a.get_height():
        var offset := pixel * stride
        var delta := 0
        for channel in 3: delta = maxi(delta, absi(int(data_a[offset + channel]) - int(data_b[offset + channel])))
        for k in thresholds.size():
            if float(delta) / 255.0 > thresholds[k]: counts[k] += 1
    return counts

func difference_image(a: Image, b: Image) -> Image:
    var out := Image.create(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8)
    for y in a.get_height():
        for x in a.get_width():
            var p := a.get_pixel(x, y)
            var q := b.get_pixel(x, y)
            var d := maxf(maxf(absf(p.r - q.r), absf(p.g - q.g)), absf(p.b - q.b))
            out.set_pixel(x, y, Color(1, 0, 0) if d > 0.0 else Color(p.r * 0.4, p.g * 0.4, p.b * 0.4))
    return out

func difference_box(a: Image, b: Image) -> Rect2i:
    var box := Rect2i()
    var first := true
    for y in a.get_height():
        for x in a.get_width():
            if a.get_pixel(x, y) != b.get_pixel(x, y):
                var point := Rect2i(x, y, 1, 1)
                box = point if first else box.merge(point)
                first = false
    return box
