extends Node3D
## Interactive preview of one actor with a runtime presentation choice.
##
## ONE actor instance (the generated inherited scene) holds the accepted classic
## frame meshes and the generated group nodes. The choice only selects which of
## the AnimationPlayer's libraries plays: "" (classic, default), "morph"
## (blend shapes, stepped: same poses) or "smooth" (tweened, opt-in). Switching
## re-plays the same clip at the same time, as `character.gd` already does when
## it swaps to its `restored/` library, so phase and state are kept.
##
## Playback itself is the runtime's own `character.gd` `_process` advance.
##
##   godot --path <preview> res://spike/preview.tscn -- --rig <key> [--state N] [--mode classic|morph|smooth]
##   keys: 1 classic, 2 morph, 3 smooth, Left/Right clip, Space pause, . step one source frame, O user override on/off
##   scripted proof: add  --demo <seconds> --out <absolute dir>

const Lib := preload("res://spike/morph_lib.gd")
const MODES := ["classic", "morph", "smooth"]

var actor: Node3D
var player: AnimationPlayer
var mode := "classic"
var clips: Array[String] = []
var clip_index := 0
var label: Label
var camera: Camera3D
var demo_seconds := 0.0
var demo_out := ""
var demo_log := []
var rig := {}

func _ready() -> void:
    var args := OS.get_cmdline_user_args()
    var key := "a6c988d014633c1f"
    var requested_state := -1
    var scene_override := ""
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
                scene_override = args[i + 1]; i += 1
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
    var path := scene_override if not scene_override.is_empty() else "%s/actors/%s" % [directory, str(rig.actors[0]).get_file()]
    actor = Lib.presentation_actor(load(path))
    actor.set("suppress_cues", true)
    add_child(actor)
    player = actor.get_node("AnimationPlayer")
    # Clips that have an alternate, most converted mesh swaps first.
    var ranked := []
    var morph_library := player.get_animation_library(&"morph") if player.has_animation_library(&"morph") else null
    for name in player.get_animation_library(&"").get_animation_list():
        var swaps := -1
        if morph_library != null and morph_library.has_animation(name):
            var animation := morph_library.get_animation(name)
            swaps = 0
            for track in animation.get_track_count():
                if animation.track_get_type(track) == Animation.TYPE_BLEND_SHAPE:
                    swaps += maxi(0, animation.track_get_key_count(track) - 1)
        if float(player.get_animation(name).get_meta("source_fps", 0.0)) > 0.0:
            ranked.append([swaps, str(name)])
    ranked.sort_custom(func(a, b): return a[0] > b[0])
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
    label = Label.new()
    label.position = Vector2(12, 8)
    layer.add_child(label)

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

## The whole presentation switch. Returns what it preserved, for the proof log.
func apply_mode(next: String) -> Dictionary:
    var clip := clips[clip_index]
    var before_position := player.current_animation_position
    var before_frame := int(actor.get("frame_index"))
    var was_playing := player.is_playing()
    var target := clip
    if next != "classic" and player.has_animation(StringName("%s/%s" % [next, clip])):
        target = "%s/%s" % [next, clip]
    # A classic clip has no keys for group nodes: hide them before it plays.
    if not target.contains("/"):
        for node in actor.get_node("Channels").find_children("*", "MeshInstance3D", true, false):
            if node.has_meta("morph_group"): (node as MeshInstance3D).visible = false
    player.play(StringName(target))
    player.seek(before_position, true, true)
    if not was_playing: player.pause()
    mode = next
    return {
        "mode": next, "clip_played": target, "position_before": before_position, "position_after": player.current_animation_position,
        "frame_before": before_frame, "frame_after": int(actor.get("frame_index")), "state": int(actor.get("current_state")),
    }

func _process(_delta: float) -> void:
    if label == null or player == null: return
    var clip := player.get_animation(player.assigned_animation) if player.assigned_animation != &"" else null
    label.text = "%s   mode: %s (playing %s)\n%s   t=%.3f s   source frame %d / %d   %s\n1 classic   2 morph (same poses)   3 smooth (opt-in)   Left/Right clip   Space pause   . step" % [
        str(rig.family), mode, str(player.assigned_animation), clips[clip_index], player.current_animation_position,
        int(actor.get("frame_index")), int(clip.get_meta("source_frames", 1)) if clip != null else 0,
        "" if player.is_playing() else "[paused]"]

func _unhandled_input(event: InputEvent) -> void:
    if not (event is InputEventKey and event.pressed and not event.echo): return
    match (event as InputEventKey).keycode:
        KEY_1: apply_mode("classic")
        KEY_2: apply_mode("morph")
        KEY_3: apply_mode("smooth")
        KEY_RIGHT: select_clip(clip_index + 1)
        KEY_LEFT: select_clip(clip_index - 1)
        KEY_SPACE:
            if player.is_playing(): player.pause()
            else: player.play()
        KEY_PERIOD:
            var fps := float(player.get_animation(player.assigned_animation).get_meta("source_fps", 1.0))
            player.pause()
            player.seek(fmod(player.current_animation_position + 1.0 / fps, player.get_animation(player.assigned_animation).length), true, true)

## Scripted proof of the runtime toggle: the clip keeps playing through the
## runtime's advance while the presentation is switched every few frames.
func run_demo() -> void:
    await get_tree().process_frame
    if not demo_out.is_empty(): DirAccess.make_dir_recursive_absolute(demo_out)
    var started := Time.get_ticks_msec()
    var toggles := 0
    var order := ["morph", "classic", "smooth", "classic", "morph", "smooth"]
    var failures := 0
    while (Time.get_ticks_msec() - started) / 1000.0 < demo_seconds:
        for wait in 7: await get_tree().process_frame
        var next: String = order[toggles % order.size()]
        var from := mode
        # Same instant, both representations: what is drawn must be the same
        # when switching between classic and morph.
        var before_keys := Lib.triangle_keys(actor)
        var entry := apply_mode(next)
        var after_keys := Lib.triangle_keys(actor)
        entry["from"] = from
        entry["position_preserved"] = entry.position_before == entry.position_after
        entry["frame_preserved"] = entry.frame_before == entry.frame_after
        if from != "smooth" and next != "smooth":
            entry["drawn_identical_across_toggle"] = before_keys == after_keys
            if before_keys != after_keys: failures += 1
        if not entry.position_preserved or not entry.frame_preserved: failures += 1
        demo_log.append(entry)
        toggles += 1
        if not demo_out.is_empty() and toggles <= 6:
            await RenderingServer.frame_post_draw
            get_viewport().get_texture().get_image().save_png("%s/toggle_%02d_%s.png" % [demo_out, toggles, next])
    Lib.write_json("res://report/preview-demo-%s.json" % str(rig.key), {
        "rig": rig.key, "family": rig.family, "clip": clips[clip_index], "toggles": toggles, "failures": failures, "log": demo_log,
        "note": "position/frame are compared immediately before and after each switch; playback between switches is the runtime's own advance",
    })
    print("preview demo %s: %d toggles, %d failures" % [str(rig.key), toggles, failures])
    get_tree().quit(1 if failures > 0 else 0)
