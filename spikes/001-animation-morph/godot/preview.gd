extends Node3D
## Interactive preview of one actor with a runtime presentation choice.
##
## ONE actor instance (the generated inherited scene, or a user-owned scene
## that inherits it) holds the accepted classic frame meshes and the generated
## group nodes. The controls only select which AnimationPlayer library plays:
##
##   Original frames         library ""        the accepted clips (default, faithful)
##   Morph targets           library "morph"   blend shapes, stepped keys: same poses, same timing
##   Morph targets + Tween   library "smooth"  opt-in: compatible morph keyframes and admitted
##                                             part transforms are interpolated between source frames
##
## Switching re-plays the same clip at the same time, as `character.gd` already
## does when it swaps to its `restored/` library, so clip, phase and loop
## position are kept. Playback is the runtime's own `character.gd` `_process`
## advance in every mode; cues, frame index and state are not touched.
##
## A clip without an alternate keeps playing the original frames and the status
## line says so. A tweened clip reports how many mesh changes it tweens and how
## many stay stepped, and why.
##
##   godot --path <preview> res://spike/preview.tscn -- --rig <key> [--state N] [--mode classic|morph|smooth] [--scene res://...]
##   keys: 1 original, 2 morph, T tween, Left/Right clip, Space pause, . step one source frame, S slow motion
##   scripted proof (under Xvfb): add  --demo <seconds> --out <absolute dir>

const Lib := preload("res://spike/morph_lib.gd")
## A user-owned AnimationLibrary named "user" (if the scene has one) wins.
const USER_LIBRARY := &"user"

var actor: Node3D
var player: AnimationPlayer
var mode := "classic"
var clips: Array[String] = []
var clip_index := 0
var status: Label
var details: Label
var details_panel: PanelContainer
var camera: Camera3D
var original_button: Button
var morph_button: Button
var tween_check: CheckButton
var clip_select: OptionButton
var slow_check: CheckButton
var pause_button: Button
var demo_seconds := 0.0
var demo_out := ""
var demo_log := []
var rig := {}
var scene_path := ""
var updating_controls := false
var override_warning := ""

func _ready() -> void:
    var args := OS.get_cmdline_user_args()
    var key := "a6c988d014633c1f"
    var requested_state := -1
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig":
                key = args[i + 1]; i += 1
            "--state":
                requested_state = int(args[i + 1]); i += 1
            "--mode":
                mode = args[i + 1]; i += 1
            "--scene":
                scene_path = args[i + 1]; i += 1
            "--demo":
                demo_seconds = float(args[i + 1]); i += 1
            "--out":
                demo_out = args[i + 1]; i += 1
        i += 1
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if rig.is_empty():
        push_error("preview: unknown rig " + key)
        get_tree().quit(2)
        return
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var generated_scene := "%s/actors/%s" % [directory, str(rig.actors[0]).get_file()]
    if scene_path.is_empty(): scene_path = generated_scene
    # A user-owned scene is used only while the generator's last check found it
    # compatible; otherwise the generated scene plays and the reason is shown.
    if scene_path.begins_with("res://overrides/"):
        var verdict: Variant = Lib.read_json(Lib.OUT_ROOT + "/override-status.json") if FileAccess.file_exists(Lib.OUT_ROOT + "/override-status.json") else null
        if verdict is Dictionary:
            for path in verdict.files:
                if path.get_base_dir() == scene_path.get_base_dir() and verdict.files[path].status == "incompatible":
                    override_warning = "USER OVERRIDE REFUSED (%s): %s\nplaying the generated scene instead; the user files are untouched" % [scene_path.get_file(), "; ".join(PackedStringArray(verdict.files[path].problems))]
            if not override_warning.is_empty(): scene_path = generated_scene
    actor = Lib.presentation_actor(load(scene_path))
    actor.set("suppress_cues", true)
    add_child(actor)
    player = actor.get_node("AnimationPlayer")
    # Looping clips of the rig, most tweened mesh changes first.
    var ranked := []
    var tween_library := player.get_animation_library(&"smooth") if player.has_animation_library(&"smooth") else null
    for name in player.get_animation_library(&"").get_animation_list():
        if float(player.get_animation(name).get_meta("source_fps", 0.0)) <= 0.0: continue
        var score := -1
        if tween_library != null and tween_library.has_animation(name):
            score = int(tween_library.get_animation(name).get_meta("tween_mesh_changes_tweened", 0))
        ranked.append([score, str(name)])
    ranked.sort_custom(func(a, b): return a[0] > b[0] if a[0] != b[0] else a[1] < b[1])
    for item in ranked: clips.append(item[1])
    if requested_state >= 0 and clips.has("state_%d" % requested_state):
        clip_index = clips.find("state_%d" % requested_state)
    build_stage()
    select_clip(clip_index)
    if demo_seconds > 0.0:
        run_demo()

func build_stage() -> void:
    var environment := WorldEnvironment.new()
    environment.environment = Environment.new()
    environment.environment.background_mode = Environment.BG_COLOR
    environment.environment.background_color = Color(0.18, 0.2, 0.24)
    environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    environment.environment.ambient_light_color = Color(0.55, 0.55, 0.55)
    add_child(environment)
    var light := DirectionalLight3D.new()
    light.rotation = Vector3(-0.9, 0.6, 0.0)
    add_child(light)
    camera = Camera3D.new()
    add_child(camera)
    var layer := CanvasLayer.new()
    add_child(layer)
    var panel := PanelContainer.new()
    panel.position = Vector2(10, 10)
    layer.add_child(panel)
    var column := VBoxContainer.new()
    panel.add_child(column)
    var title := Label.new()
    title.text = "Astrolabe animation-morph spike preview   %s" % str(rig.family)
    column.add_child(title)
    var row := HBoxContainer.new()
    column.add_child(row)
    var group := ButtonGroup.new()
    original_button = Button.new()
    original_button.text = "Original frames (default)"
    original_button.toggle_mode = true
    original_button.button_group = group
    original_button.pressed.connect(func(): if not updating_controls: apply_mode("classic"))
    row.add_child(original_button)
    morph_button = Button.new()
    morph_button.text = "Morph targets (same poses)"
    morph_button.toggle_mode = true
    morph_button.button_group = group
    morph_button.pressed.connect(func(): if not updating_controls: apply_mode("smooth" if tween_check.button_pressed else "morph"))
    row.add_child(morph_button)
    tween_check = CheckButton.new()
    tween_check.text = "Tween between source frames (opt-in)"
    tween_check.toggled.connect(func(on: bool): if not updating_controls: apply_mode("smooth" if on else "morph"))
    row.add_child(tween_check)
    var second := HBoxContainer.new()
    column.add_child(second)
    clip_select = OptionButton.new()
    for name in clips: clip_select.add_item(name)
    clip_select.item_selected.connect(func(index: int): select_clip(index))
    second.add_child(clip_select)
    pause_button = Button.new()
    pause_button.text = "Pause"
    pause_button.pressed.connect(toggle_pause)
    second.add_child(pause_button)
    slow_check = CheckButton.new()
    slow_check.text = "Slow motion 1/4"
    slow_check.toggled.connect(func(on: bool): Engine.time_scale = 0.25 if on else 1.0)
    second.add_child(slow_check)
    status = Label.new()
    column.add_child(status)
    # The counts and reasons of a tweened clip go to the bottom, clear of the actor.
    details_panel = PanelContainer.new()
    layer.add_child(details_panel)
    details_panel.anchor_top = 1.0
    details_panel.anchor_bottom = 1.0
    details_panel.offset_left = 10
    details_panel.offset_right = 10
    details_panel.offset_top = -10
    details_panel.offset_bottom = -10
    details_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
    details = Label.new()
    details.add_theme_font_size_override("font_size", 13)
    details_panel.add_child(details)
    if not override_warning.is_empty():
        var warning := Label.new()
        warning.text = override_warning
        warning.add_theme_color_override("font_color", Color(1.0, 0.45, 0.35))
        column.add_child(warning)

func frame_camera() -> void:
    var bounds := AABB()
    var first := true
    for drawn in Lib.drawn_instances(actor):
        var box: AABB = (drawn.node as MeshInstance3D).global_transform * (drawn.node as MeshInstance3D).get_aabb()
        bounds = box if first else bounds.merge(box)
        first = false
    var center := bounds.get_center()
    var radius := maxf(bounds.size.length() * 0.5, 0.05)
    camera.look_at_from_position(center + Vector3(0.6, 0.3, 0.75).normalized() * radius * 2.6, center, Vector3.UP)
    camera.near = maxf(radius / 200.0, 0.005)
    camera.far = radius * 50.0

func select_clip(index: int) -> void:
    clip_index = posmod(index, clips.size())
    var state := int(clips[clip_index].trim_prefix("state_"))
    # The runtime selects its classic clip; the presentation choice follows.
    actor.call("select_state", state)
    apply_mode(mode)
    frame_camera()
    if clip_select != null and clip_select.selected != clip_index: clip_select.select(clip_index)

## Which clip a presentation mode plays for the current state. A user-owned
## library wins; a mode without an alternate falls back to the original clip.
func resolve(next: String) -> String:
    var clip := clips[clip_index]
    if next != "classic":
        if player.has_animation_library(USER_LIBRARY) and player.has_animation(StringName("%s/%s" % [USER_LIBRARY, clip])) and bool(actor.get_meta("user_override_active", true)):
            return "%s/%s" % [USER_LIBRARY, clip]
        if player.has_animation(StringName("%s/%s" % [next, clip])):
            return "%s/%s" % [next, clip]
    return clip

## The whole presentation switch. Returns what it preserved, for the proof log.
func apply_mode(next: String) -> Dictionary:
    var before_position := player.current_animation_position
    var before_frame := int(actor.get("frame_index"))
    var was_playing := player.is_playing()
    var target := resolve(next)
    # Hide what the alternates add before any clip starts; an alternate clip
    # then shows what it uses (see Lib.reset_alternates).
    Lib.reset_alternates(actor)
    player.play(StringName(target))
    player.seek(before_position, true, true)
    if not was_playing: player.pause()
    mode = next
    updating_controls = true
    if original_button != null:
        original_button.set_pressed_no_signal(mode == "classic")
        morph_button.set_pressed_no_signal(mode != "classic")
        tween_check.set_pressed_no_signal(mode == "smooth")
    updating_controls = false
    return {
        "mode": next, "clip_played": target, "position_before": before_position, "position_after": player.current_animation_position,
        "frame_before": before_frame, "frame_after": int(actor.get("frame_index")), "state": int(actor.get("current_state")),
    }

func toggle_pause() -> void:
    if player.is_playing(): player.pause()
    else: player.play()
    pause_button.text = "Pause" if player.is_playing() else "Play"

const STEPPED_WORDS := {
    "count_differs": "different point or triangle count",
    "material_differs": "another texture and other UVs",
    "material_switch": "texture swap",
    "mirrored": "mirror twin of the part (reversed winding)",
    "empty": "one side has no mesh",
    "same_mesh": "same mesh under two slots (nothing changes)",
    "topology_other": "triangles differ beyond quad-diagonal flips",
    "no_shared_triangle": "no triangle in common",
    "transform interval not admitted (w)": "loop wrap of a state that does not loop to itself",
    "transform interval not admitted (h)": "next frame uses another hierarchy table",
    "transform interval not admitted (c)": "channel sits in another column of the next frame",
    "transform interval not admitted (a)": "channel has no sample in the next frame",
}

## What is actually playing, in words; never claims a tween that is not there.
func describe() -> String:
    var assigned := str(player.assigned_animation)
    var clip := player.get_animation(player.assigned_animation) if player.assigned_animation != &"" else null
    if clip == null: return ""
    var what := "ORIGINAL frame meshes, stepped (faithful)"
    if assigned.begins_with("morph/"):
        what = "MORPH targets, stepped keys: same poses and timing as the original frames"
    elif assigned.begins_with("smooth/"):
        var changes := int(clip.get_meta("tween_mesh_changes", 0))
        var tweened := int(clip.get_meta("tween_mesh_changes_tweened", 0))
        var classes: Dictionary = clip.get_meta("tween_tweened_by_class", {})
        var stepped: Dictionary = clip.get_meta("tween_stepped_by_reason", {})
        what = "TWEENED (opt-in): %d of %d mesh changes move their points between source frames" % [tweened, changes]
        if int(classes.get("uv_step", 0)) + int(classes.get("flip_step", 0)) > 0:
            what += "\n   of those, %d change UVs and %d flip quad diagonals AT the source frame (never interpolated)" % [int(classes.get("uv_step", 0)), int(classes.get("flip_step", 0))]
        if changes > tweened:
            var reasons: Array = stepped.keys()
            reasons.sort_custom(func(x, y): return int(stepped[x]) > int(stepped[y]))
            what += "\n   %d stay stepped (original frame meshes):" % (changes - tweened)
            for reason in reasons.slice(0, 6): what += "\n      %d %s" % [int(stepped[reason]), str(STEPPED_WORDS.get(reason, reason))]
        what += "\n   part transforms: %d intervals interpolated" % int(clip.get_meta("tween_transform_intervals_tweened", 0))
        var held: Dictionary = clip.get_meta("tween_transform_held_by_reason", {})
        for reason in held: what += "\n      %d held: %s" % [int(held[reason]), str(reason)]
    elif assigned.begins_with(str(USER_LIBRARY) + "/"):
        what = "USER-OWNED clip (override library)"
    if mode != "classic" and not assigned.contains("/"):
        what = "no %s alternate for this clip: playing ORIGINAL frames, stepped" % ("tweened" if mode == "smooth" else "morph")
    return "%s   t=%.3f s   source frame %d / %d   %s\nplaying %s:\n   %s" % [
        clips[clip_index], player.current_animation_position, int(actor.get("frame_index")), int(clip.get_meta("source_frames", 1)),
        "" if player.is_playing() else "[paused]", assigned, what]

func _process(_delta: float) -> void:
    if status == null or player == null: return
    var lines := describe().split("\n")
    status.text = "\n".join(lines.slice(0, 3))
    details.text = "\n".join(lines.slice(3))
    details_panel.visible = lines.size() > 3

func _unhandled_input(event: InputEvent) -> void:
    if not (event is InputEventKey and event.pressed and not event.echo): return
    match (event as InputEventKey).keycode:
        KEY_1: apply_mode("classic")
        KEY_2: apply_mode("morph")
        KEY_T: apply_mode("morph" if mode == "smooth" else "smooth")
        KEY_RIGHT: select_clip(clip_index + 1)
        KEY_LEFT: select_clip(clip_index - 1)
        KEY_SPACE: toggle_pause()
        KEY_S: slow_check.button_pressed = not slow_check.button_pressed
        KEY_PERIOD:
            var fps := float(player.get_animation(player.assigned_animation).get_meta("source_fps", 1.0))
            if player.is_playing(): toggle_pause()
            player.seek(fmod(player.current_animation_position + 1.0 / fps, player.get_animation(player.assigned_animation).length), true, true)

## Scripted proof of the runtime controls: the clip keeps playing through the
## runtime's own advance while the visible controls are operated.
func run_demo() -> void:
    await get_tree().process_frame
    if not demo_out.is_empty(): DirAccess.make_dir_recursive_absolute(demo_out)
    var started := Time.get_ticks_msec()
    var toggles := 0
    var order := ["morph", "classic", "smooth", "classic", "morph", "smooth", "morph"]
    var failures := 0
    var wraps := 0
    var previous_position := 0.0
    while (Time.get_ticks_msec() - started) / 1000.0 < demo_seconds:
        for wait in 7:
            await get_tree().process_frame
            if player.current_animation_position < previous_position: wraps += 1
            previous_position = player.current_animation_position
        var next: String = order[toggles % order.size()]
        var from := mode
        var before_keys := Lib.triangle_keys(actor)
        var before_position := player.current_animation_position
        var before_frame := int(actor.get("frame_index"))
        var before_clip := clips[clip_index]
        # Operate the on-screen controls themselves, as a click would.
        match next:
            "classic": original_button.pressed.emit()
            "morph":
                if tween_check.button_pressed: tween_check.button_pressed = false
                else: morph_button.pressed.emit()
            "smooth": tween_check.button_pressed = true
        var after_keys := Lib.triangle_keys(actor)
        var entry := {
            "from": from, "to": mode, "clip": before_clip, "clip_played": str(player.assigned_animation), "status": describe(),
            "position_before": before_position, "position_after": player.current_animation_position,
            "frame_before": before_frame, "frame_after": int(actor.get("frame_index")),
            "position_preserved": before_position == player.current_animation_position,
            "frame_preserved": before_frame == int(actor.get("frame_index")),
            "controls": {"original": original_button.button_pressed, "morph": morph_button.button_pressed, "tween": tween_check.button_pressed},
        }
        if mode != next: failures += 1
        # Original <-> morph at the same instant must draw the same thing. A
        # user-owned scene is exempt: its material and clip are the user's.
        if from != "smooth" and next != "smooth":
            entry["drawn_identical_across_switch"] = before_keys == after_keys
            if before_keys != after_keys and not scene_path.begins_with("res://overrides/"): failures += 1
        if not entry.position_preserved or not entry.frame_preserved: failures += 1
        demo_log.append(entry)
        toggles += 1
        if not demo_out.is_empty() and toggles <= 7:
            await RenderingServer.frame_post_draw
            get_viewport().get_texture().get_image().save_png("%s/control_%02d_%s.png" % [demo_out, toggles, next])
    Lib.write_json("res://report/preview-demo-%s%s.json" % [str(rig.key), "-user" if scene_path.begins_with("res://overrides/") else ""], {
        "rig": rig.key, "family": rig.family, "scene": scene_path, "override_warning": override_warning, "clip": clips[clip_index], "switches": toggles, "failures": failures,
        "loop_wraps_during_demo": wraps, "log": demo_log,
        "note": "position and source frame are compared immediately before and after each switch; playback between switches is the runtime's own advance",
    })
    print("preview demo %s: %d control switches, %d loop wraps, %d failures" % [str(rig.key), toggles, wraps, failures])
    get_tree().quit(1 if failures > 0 else 0)
