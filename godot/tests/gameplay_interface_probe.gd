extends SceneTree
## Developer start (ASTROLABE_START_LEVEL) -> the level's own AI driving its
## GamePlay Interfaces (Proc_GPI_*). Watches the interfaces for SECONDS of play
## and reports every change the level's scripts make by themselves. Then, with
## `direct`, calls the entry points on the level's real interface nodes with
## the names its scripts use and checks each result against the source
## behavior (00446ac0, 00446a20, 00447190, 00447270, 00447300, 00446b80 and
## the animation step 00421fc0). `enter=ACTOR:NORMAL` first asks that actor's
## Brain for a normal behavior, as another actor's script would (the compass
## dummy of the ciel levels waits for the level script; the race actors for
## the talk that starts a race), so the watch sees that behavior's own
## compiled calls. `shot=PATH` saves rendered frames (not when headless).
## usage: godot --path godot --headless --script res://tests/gameplay_interface_probe.gd -- OUT.json [SECONDS] [direct] [enter=ACTOR:NORMAL] [shot=PATH]
var report: Dictionary = {"outcome": "running", "checks": [], "changes": []}
var evidence_path := ""
var shot_path := ""
var game: Node
var interfaces: Control

func _initialize() -> void:
	call_deferred("run")

func finish(message: String) -> void:
	var failed: Array = report["checks"].filter(func(check): return not check["passed"])
	report["outcome"] = "failed" if failed or not message.is_empty() else "passed"
	report["message"] = message
	var file := FileAccess.open(evidence_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("GAMEPLAY_INTERFACE_PROBE ", JSON.stringify({"outcome": report["outcome"], "message": message, "failed": failed, "changes": report["changes"].size()}))
	quit(0 if report["outcome"] == "passed" else 1)

func check(name: String, passed: bool, detail: Variant) -> void:
	report["checks"].append({"name": name, "passed": passed, "detail": detail})

func shot(suffix: String) -> void:
	if shot_path.is_empty() or DisplayServer.get_name() == "headless": return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(shot_path.get_basename() + suffix + ".png")

## Everything a Proc_GPI call can change, except the angles (reported apart).
func state() -> Dictionary:
	var result := {}
	for gpi in interfaces.call("_interfaces"):
		var lists := {}
		for list in gpi.texture_lists():
			var item: Node = list.current_item()
			lists[list.source_name] = {"shown": list.shown, "current": item.source_name if item != null else ""}
		var texts := {}
		for item in gpi.texts(): texts[item.source_name] = item.text
		result[gpi.source_name] = {"drawn": gpi.drawn, "visible": gpi.visible, "slide_busy": gpi.slide_busy, "slide_offset": [gpi.slide_offset.x, gpi.slide_offset.y], "lists": lists, "texts": texts}
	return result

func angles() -> Dictionary:
	var result := {}
	for gpi in interfaces.call("_interfaces"):
		for list in gpi.texture_lists():
			for item in list.get_children():
				if "source_rotation" in item: result["%s/%s/%s" % [gpi.source_name, list.source_name, item.source_name]] = item.source_rotation
	return result

func frames(count: int) -> void:
	for index in count: await process_frame

func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	evidence_path = arguments[0]
	var seconds := float(arguments[1]) if arguments.size() > 1 else 20.0
	var direct := arguments.has("direct")
	for argument in arguments:
		if argument.begins_with("shot="): shot_path = argument.trim_prefix("shot=")
	root.size = Vector2i(1024, 768)
	var menu := (load("res://game/bootstrap.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	current_scene = menu
	var deadline := Time.get_ticks_msec() + 180000
	while (current_scene == null or current_scene == menu or not bool(current_scene.get("ready_to_play"))) and Time.get_ticks_msec() < deadline:
		await process_frame
	game = current_scene
	if game == null or game == menu or not bool(game.get("ready_to_play")):
		finish("the developer start did not reach play within 180 seconds")
		return
	report["level"] = str(game.get("level_path"))
	var level: Node = game.get("level")
	var screen := level.get_node_or_null("AstrolabeUI")
	interfaces = screen.get("gameplay_interfaces") as Control if screen != null else null
	if interfaces == null:
		finish("the level's screen has no GamePlay Interfaces")
		return
	report["initial"] = state()
	for argument in arguments:
		if not argument.begins_with("enter="): continue
		var request := argument.trim_prefix("enter=")
		var actor_path := request.get_slice(":", 0) + ":" + request.get_slice(":", 1)
		var paths: Dictionary = level.get_meta("source_actor_nodes", {})
		var actor: Node = level.get_node_or_null(paths.get(actor_path, NodePath()))
		var brain: Node = actor.get_node_or_null("Brain") if actor != null else null
		check("the_requested_actor_has_a_brain", brain != null, actor_path)
		if brain != null:
			brain.call("change_normal", int(request.get_slice(":", 2)), false)
			report["entered"] = {"actor": actor_path, "model": str(brain.get("source_model_path")), "normal": int(request.get_slice(":", 2))}
	check("the_interfaces_sit_between_the_hud_and_the_letterbox", interfaces.get_parent() == screen.get_node("Canvas") and interfaces.get_index() == screen.get_node("Canvas/Hud").get_index() + 1 and interfaces.get_index() < screen.get_node("Canvas/Letterbox").get_index(), interfaces.get_path())
	# What the level's own scripts do.
	var previous := state()
	var turned := angles()
	var turns := {}
	var elapsed := 0.0
	while elapsed < seconds:
		await physics_frame
		elapsed += 1.0 / Engine.physics_ticks_per_second
		var current := state()
		if current != previous:
			var changed := {}
			for name in current:
				if current[name] != previous[name]: changed[name] = current[name]
			report["changes"].append({"seconds": snappedf(elapsed, 0.01), "interfaces": changed, "running_animations": interfaces.get("_animations").size()})
			previous = current
		var now := angles()
		for key in now:
			if now[key] != turned[key]:
				var entry: Dictionary = turns.get(key, {"stores": 0, "least": now[key], "most": now[key]})
				entry["stores"] += 1
				entry["least"] = minf(entry["least"], now[key])
				entry["most"] = maxf(entry["most"], now[key])
				entry["last"] = now[key]
				turns[key] = entry
		turned = now
	report["rotations"] = turns
	report["final"] = state()
	report["running"] = []
	for animation in interfaces.get("_animations"):
		report["running"].append({"kind": animation["kind"], "edges": Array(animation["edges"]), "uv": Array(animation["uv"]), "remaining": animation["remaining"]})
	report["wide_screen"] = interfaces.get("suppressed")
	await shot("-watch")
	var failures := []
	var stand_ins := []
	for brain in level.find_children("Brain", "Node", true, false):
		var failure := str(brain.get("unsupported_failure"))
		if failure.contains("GamePlay Interface"): failures.append({"model": str(brain.get("source_model_path")), "failure": failure.left(200)})
	check("no_brain_failed_on_a_gameplay_interface_call", failures.is_empty(), failures)
	check("the_level_ai_changed_an_interface", not report["changes"].is_empty() or not turns.is_empty(), {"changes": report["changes"].size(), "rotations": turns.size()})
	# The direct checks need the interfaces to themselves: not beside a
	# behavior that was entered and keeps storing its own values.
	if direct and not report.has("entered"): await direct_checks()
	finish("")

## The entry points, on the level's own nodes. These are direct calls, not
## the level's compiled statements.
func direct_checks() -> void:
	var names := {}
	for gpi in interfaces.call("_interfaces"): names[gpi.source_name.to_lower()] = gpi
	check("an_unknown_interface_is_refused", not interfaces.call("source_set_draw", "no such interface", 1) and not interfaces.call("source_slide", "no such interface"), names.keys())
	if names.has("sablier"): await hourglass(names["sablier"])
	for name in ["compteurnids", "boussole", "boussoleavectour"]:
		if names.has(name): await slide(names[name], name)
	if names.has("compteurglobulus"): await instant_slide(names["compteurglobulus"])
	for name in ["boussole", "boussoleavectour"]:
		if names.has(name): await rotation(names[name], name)
	for name in ["compteurnids", "compteurglobulus"]:
		if names.has(name): text(names[name], name)

## The race's own sequence (model of the race actor): two images, show, the
## stream, then both sand windows moving for the race's time.
func hourglass(gpi: Control) -> void:
	var up: Control = gpi.source_list("listglassup")
	var down: Control = gpi.source_list("listglassdown")
	interfaces.call("source_set_draw", "sablier", 0)
	var ok: bool = interfaces.call("source_set_image", "sablier", "standbylistglassdown", "fulldown") and interfaces.call("source_set_image", "sablier", "listglassup", "emptyglassup") and interfaces.call("source_set_draw", "sablier", 1)
	await frames(2)
	check("hourglass_set_image_and_draw", ok and gpi.drawn and gpi.visible != interfaces.get("suppressed") and gpi.source_list("standbylistglassdown").current_item().source_name == "FullDown" and up.current_item().source_name == "EmptyGlassUp" and up.current_item().visible, state()["Sablier"])
	await shot("-hourglass")
	# 00446a20 stores whatever the item lookup returns: an unknown image
	# leaves the list drawing nothing.
	var unknown: bool = interfaces.call("source_set_image", "sablier", "standbylistglassdown", "no such image")
	check("an_unknown_image_empties_the_list", unknown and gpi.source_list("standbylistglassdown").current_item() == null, gpi.source_list("standbylistglassdown").current)
	interfaces.call("source_set_image", "sablier", "standbylistglassdown", "streamdown")
	var started: bool = interfaces.call("source_moving_uv", "sablier", "listglassup", "fullglassup", "emptyglassup", 2000) and interfaces.call("source_moving_uv", "sablier", "listglassdown", "emptyglassdown", "fullglassdown", 2000)
	var animations: Array = interfaces.get("_animations")
	check("moving_uv_takes_the_lists_place", started and animations.size() == 2 and not up.shown and not down.shown and up.current_item().source_name == "EmptyGlassUp" and down.current_item().source_name == "FullGlassDown", {"animations": animations.size()})
	# FullGlassUp is (0,29)-(63,63) with v from 0.46875: 64 pixels per unit of
	# v from y -1. EmptyGlassDown is (0,111)-(63,127) with v from 0.75: 64 per
	# unit from y 63.
	var first: Dictionary = animations[0]
	var second: Dictionary = animations[1]
	check("moving_uv_scale_and_origin", first["scale"] == Vector2(63, 64) and first["origin"] == Vector2(0, -1) and second["scale"] == Vector2(63, 64) and second["origin"] == Vector2(0, 63), {"up": [first["scale"], first["origin"]], "down": [second["scale"], second["origin"]]})
	var first_tops := [first["edges"][1], second["edges"][1]]
	var tops := first_tops
	var whole := true
	var windows_match := true
	var hidden := true
	var one_way := true
	var samples := 0
	var deadline := Time.get_ticks_msec() + 30000
	var half_shot := false
	await shot("-moving-uv-start")
	while interfaces.get("_animations").size() == 2 and Time.get_ticks_msec() < deadline:
		var now := [first["edges"][1], second["edges"][1]]
		one_way = one_way and now[0] >= tops[0] and now[1] <= tops[1]
		tops = now
		for value in now: whole = whole and value == roundf(value)
		# The window is the rectangle's, through the scale and the origin.
		windows_match = windows_match and is_equal_approx(first["uv"][1], (now[0] + 1.0) / 64.0) and is_equal_approx(second["uv"][1], (now[1] - 63.0) / 64.0)
		hidden = hidden and not up.shown and not down.shown
		samples += 1
		if not half_shot and first["remaining"] < 1000.0:
			half_shot = true
			await shot("-moving-uv-running")
		await process_frame
	check("moving_uv_moves_whole_pixels_one_way", samples > 10 and whole and windows_match and one_way and hidden and first_tops == [29.0, 111.0] and tops[0] > 55.0 and tops[1] < 91.0, {"frames": samples, "first": first_tops, "last": tops})
	await frames(2)
	check("moving_uv_end_shows_the_new_image", interfaces.get("_animations").is_empty() and up.shown and down.shown and up.current_item().visible and down.current_item().visible and down.current_item().source_name == "FullGlassDown", state()["Sablier"])
	# Hiding frees the animations and leaves their lists hidden (00422a70).
	interfaces.call("source_moving_uv", "sablier", "listglassup", "fullglassup", "emptyglassup", 5000)
	interfaces.call("source_set_draw", "sablier", 0)
	await frames(2)
	check("hiding_cancels_without_restoring_the_list", interfaces.get("_animations").is_empty() and not up.shown and not gpi.visible and not gpi.drawn, state()["Sablier"])
	# Wide screen hides the interfaces, not their state (00428200).
	var wide: bool = interfaces.get("suppressed")
	interfaces.call("source_set_draw", "sablier", 1)
	interfaces.set("suppressed", true)
	await frames(2)
	var hidden_wide: bool = gpi.drawn and not gpi.visible
	interfaces.set("suppressed", false)
	await frames(2)
	check("wide_screen_hides_a_drawn_interface", hidden_wide and gpi.visible, null)
	interfaces.set("suppressed", wide)
	interfaces.call("source_set_draw", "sablier", 0)
	check("moving_uv_refuses_an_unknown_image", not interfaces.call("source_moving_uv", "sablier", "listglassup", "fullglassup", "no such image", 1000), null)
	# Back to the imported state.
	up.shown = true
	interfaces.call("source_set_image", "sablier", "listglassup", "fullglassup")
	interfaces.call("source_set_image", "sablier", "listglassdown", "emptyglassdown")
	interfaces.call("source_set_image", "sablier", "standbylistglassdown", "emptydown")

func slide(gpi: Control, name: String) -> void:
	# Wait out a slide the level itself started.
	var patience := Time.get_ticks_msec() + 30000
	while gpi.slide_busy and Time.get_ticks_msec() < patience: await process_frame
	var before: bool = gpi.drawn
	var offset: Vector2 = gpi.slide_offset
	var target: Vector2 = gpi.slide_target
	var images := 0
	for list in gpi.texture_lists():
		if list.current_item() != null: images += 1
	var count: int = interfaces.get("_animations").size()
	var accepted: bool = interfaces.call("source_slide", name)
	var animations: Array = interfaces.get("_animations")
	check(name + "_slide_starts", accepted and gpi.drawn != before and gpi.slide_busy and animations.size() == count + images and gpi.slide_offset == target and gpi.slide_target == offset, {"animations": animations.size() - count, "images": images})
	# A second request while it runs changes nothing.
	interfaces.call("source_slide", name)
	check(name + "_slide_is_ignored_while_busy", interfaces.get("_animations").size() == count + images and gpi.drawn != before and gpi.slide_offset == target, null)
	var first: Dictionary = animations[count]
	var item: Control = null
	for list in gpi.texture_lists():
		if list.current_item() != null:
			item = list.current_item()
			break
	var home: PackedFloat32Array = item.source_edges()
	var start := Vector2(first["edges"][0], first["edges"][1])
	await process_frame
	check(name + "_slide_starts_at_the_offset", start == Vector2(home[0], home[1]) + offset and not gpi.visible, {"start": start, "home": [home[0], home[1]], "offset": offset})
	var steps := 0
	var deadline := Time.get_ticks_msec() + 30000
	var halfway := false
	while gpi.slide_busy and Time.get_ticks_msec() < deadline:
		if not halfway and first["remaining"] < gpi.slide_milliseconds * 0.5:
			halfway = true
			await shot("-%s-sliding" % name)
		await process_frame
		steps += 1
	var last := Vector2(first["edges"][0], first["edges"][1])
	await frames(2)
	await shot("-%s-after-slide" % name)
	check(name + "_slide_ends_at_the_target", not gpi.slide_busy and interfaces.get("_animations").size() == count and last.distance_to(Vector2(home[0], home[1]) + target) < 12.0 and gpi.visible == (gpi.drawn and not interfaces.get("suppressed")), {"last": last, "target": target, "frames": steps, "drawn": gpi.drawn})
	# And back, so the level keeps the state its scripts left.
	interfaces.call("source_slide", name)
	deadline = Time.get_ticks_msec() + 30000
	while gpi.slide_busy and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(2)
	check(name + "_second_slide_runs_back", gpi.drawn == before and gpi.slide_offset == offset and gpi.slide_target == target and gpi.visible == (before and not interfaces.get("suppressed")), {"drawn": gpi.drawn})

## CompteurGlobulus slides in no time: one frame at the offset, then shown.
func instant_slide(gpi: Control) -> void:
	var before: bool = gpi.drawn
	var accepted: bool = interfaces.call("source_slide", "compteurglobulus")
	var busy: bool = gpi.slide_busy
	await frames(3)
	check("a_slide_of_no_time_only_toggles", accepted and busy and gpi.slide_milliseconds == 0 and not gpi.slide_busy and gpi.drawn != before and gpi.visible == (gpi.drawn and not interfaces.get("suppressed")) and interfaces.get("_animations").is_empty(), {"drawn": gpi.drawn})
	interfaces.call("source_slide", "compteurglobulus")
	await frames(3)

func rotation(gpi: Control, name: String) -> void:
	var list: Control = gpi.texture_lists()[0]
	var item: Control = list.current_item()
	var kept: float = item.source_rotation
	var item_name: String = item.source_name.to_lower()
	# With no time the angle is stored and the list keeps drawing the image.
	var stored: bool = interfaces.call("source_rotation", name, list.source_name.to_lower(), item_name, 0.5, 0)
	await frames(2)
	check(name + "_rotation_at_once", stored and is_equal_approx(item.source_rotation, 0.5) and is_equal_approx(item.rotation, 0.5) and item.flip_v != item.source_flip_v and list.shown and item.pivot_offset == item.size * 0.5, {"rotation": item.rotation, "flip_v": item.flip_v})
	interfaces.call("source_rotation", name, list.source_name.to_lower(), item_name, 0.0, 0)
	await frames(2)
	check(name + "_no_angle_is_not_mirrored", item.rotation == 0.0 and item.flip_v == item.source_flip_v, item.flip_v)
	# With a time the whole texture turns in the list's place.
	var count: int = interfaces.get("_animations").size()
	interfaces.call("source_rotation", name, list.source_name.to_lower(), item_name, 1.0, 400)
	var animations: Array = interfaces.get("_animations")
	var running: bool = animations.size() == count + 1 and not list.shown and is_equal_approx(item.source_rotation, 1.0)
	var first: Dictionary = animations[count] if animations.size() > count else {}
	var began: float = first.get("angle", -1.0)
	var angle := began
	var growing := true
	var steps := 0
	var deadline := Time.get_ticks_msec() + 30000
	while interfaces.get("_animations").size() > count and Time.get_ticks_msec() < deadline:
		growing = growing and first["angle"] >= angle
		angle = first["angle"]
		await process_frame
		steps += 1
	await frames(2)
	check(name + "_timed_rotation", running and steps > 3 and growing and began == 0.0 and angle < 1.05 and list.shown and item.visible, {"frames": steps, "last": angle})
	interfaces.call("source_rotation", name, list.source_name.to_lower(), item_name, kept, 0)

func text(gpi: Control, name: String) -> void:
	var item: Label = gpi.texts()[0]
	var kept := item.text
	var before := item.position
	var item_name: String = item.source_name.to_lower()
	var ok: bool = interfaces.call("source_set_text_number", name, item_name, 7)
	var one := item.position
	var seven := item.text
	interfaces.call("source_set_text_number", name, item_name, -12)
	var wide := item.position
	var negative := item.text
	# FON centres the string: a longer one starts further left, on one line.
	check(name + "_text_number", ok and seven == "7" and negative == "-12" and wide.x < one.x and is_equal_approx(wide.y, one.y) and not interfaces.call("source_set_text_number", name, "no such text", 1), {"before": before, "one_digit": one, "three_characters": wide, "center": item.center})
	interfaces.call("source_set_text", name, item_name, kept)
