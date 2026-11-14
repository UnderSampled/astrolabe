extends SceneTree
## Developer start (ASTROLABE_START_LEVEL) -> the camera procedures of the
## compiled AI: Camera_MoveTarget, MoveLookTarget and MoveShift (4-150 to
## 4-152), Camera_SetPosition (4-165), Camera_SetCameraPosition (4-175) and
## Camera_SetTargetPosition (4-176).
##
## First it watches every SourceCamera of the level for SECONDS of play and
## reports what the level's own scripts change: an offset vector, the supplied
## focus with parameter flags 0x10, or an eye that jumps. With "perturb" as the
## third argument each camera's three offsets are moved off their values first,
## so a script that restores them (mode -1) shows as a change too. With "look"
## it then drives the camera model's own first-person look rules through the
## real look binding (run_look_chain).
##
## Then it calls the same entry points the compiled code calls, on the level's
## primary camera with its real target and sectors, and checks each result
## against the source behavior (hype-decomp 00547200, 005491b0, 005483a0,
## 005285f0).
## usage: godot --path godot --headless --script res://tests/camera_procedures_probe.gd -- OUT.json [SECONDS] [perturb|look]
const StandInReport := preload("res://addons/astrolabe/behavior/stand_in_report.gd")
const SourceCamera := preload("res://addons/astrolabe/camera/source_camera.gd")
const CAMERA_FAILURES := ["SourceCamera offset", "for the optimal position", "for a camera position"]

var report: Dictionary = {"outcome": "running", "checks": [], "changes": []}
var evidence_path := ""
var game: Node

func _initialize() -> void:
	call_deferred("run")

func finish(message: String) -> void:
	var failed: Array = report["checks"].filter(func(check): return not check["passed"])
	report["outcome"] = "failed" if failed or not message.is_empty() else "passed"
	report["message"] = message
	var file := FileAccess.open(evidence_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("CAMERA_PROCEDURES_PROBE ", JSON.stringify({"outcome": report["outcome"], "message": message, "failed": failed,
		"changes": report["changes"].size(), "placement": report.get("optimal_placement", "")}))
	quit(0 if report["outcome"] == "passed" else 1)

func check(name: String, passed: bool, detail: Variant) -> void:
	report["checks"].append({"name": name, "passed": passed, "detail": detail})

## AI vectors are source coordinates; the support code stores native ones.
func source_point(native: Vector3) -> Vector3:
	return Vector3(native.x, -native.z, native.y)

func triple(value: Vector3) -> Array:
	return [snappedf(value.x, 0.001), snappedf(value.y, 0.001), snappedf(value.z, 0.001)]

func state_of(camera: Node) -> Dictionary:
	var owner := camera.get_parent() as Node3D
	return {
		"target_offset": camera.get("mode_zero_target_offset"),
		"look_offset": camera.get("mode_zero_look_offset"),
		"shift": camera.get("mode_zero_actor_offset"),
		"flags": int(camera.get("mode_zero_parameter_flags")),
		"supplied_focus": camera.get("_supplied_focus") if bool(camera.get("_supplied_focus_pending")) else null,
		"eye": owner.global_position,
	}

func camera_failures() -> Array:
	var found := []
	for key in StandInReport.reached_keys:
		var entry: Dictionary = StandInReport.reached_keys[key]
		for text in CAMERA_FAILURES:
			if str(entry["context"]).contains(text):
				found.append({"id": entry["id"], "context": str(entry["context"]).left(160), "count": entry["count"]})
				break
	return found

## The camera model's own first-person look rules (fix 437): with the look
## binding held and the main actor's Brain reporting its look state (dsg 17 set,
## dsg 18 clear), normal 0 goes to normal 7, whose schedule runs
## Camera_MoveShift and Camera_SetCameraPosition and continues to normal 8;
## releasing the binding resets the camera and returns to normal 0. The probe
## holds the real input action and sets the two designer variables itself: the
## crossbow draw that sets them in play needs inventory state this start lacks.
func run_look_chain(camera: Camera3D, owner: Node3D, target: Node3D) -> void:
	var camera_brain := owner.get_node_or_null("Brain")
	var actor_brain: Node = camera_brain.get("actor_brain_0") if camera_brain != null else null
	if camera_brain != null and not is_instance_valid(actor_brain):
		actor_brain = camera_brain.get_node_or_null(camera_brain.get("actor_brain_0_path"))
	if camera_brain == null or not is_instance_valid(actor_brain) or not InputMap.has_action("BT_Camera_Look"):
		check("look_chain_has_its_actors", false, "no camera Brain, main actor Brain or look action")
		return
	var waited := 0
	while int(camera_brain.get("current_normal")) != 0 and waited < 600:
		await physics_frame
		waited += 1
	var normals := [int(camera_brain.get("current_normal"))]
	var window_before: Vector2 = camera.get("mode_zero_distance")
	var in_look := {}
	Input.action_press("BT_Camera_Look")
	for frame in 90:
		actor_brain.set("dsg_17", true)
		actor_brain.set("dsg_18", false)
		await physics_frame
		var normal := int(camera_brain.get("current_normal"))
		if normal != normals[-1]: normals.append(normal)
		if normal == 8 and in_look.is_empty():
			var anchor: Vector3 = target.global_position + target.global_basis.orthonormalized() * camera.get("mode_zero_actor_offset")
			in_look = {"window": camera.get("mode_zero_distance"), "eye_to_anchor": snappedf(owner.global_position.distance_to(anchor), 0.001),
				"shift": triple(camera.get("mode_zero_actor_offset")), "motion_mode": int(camera.get("motion_mode"))}
	Input.action_release("BT_Camera_Look")
	actor_brain.set("dsg_17", false)
	for frame in 90:
		await physics_frame
		var normal := int(camera_brain.get("current_normal"))
		if normal != normals[-1]: normals.append(normal)
	report["look_chain"] = {"normals": normals, "in_look": in_look, "window_before": window_before, "window_after": camera.get("mode_zero_distance"),
		"camera_brain_running": bool(camera_brain.get("running")), "camera_brain_failure": str(camera_brain.get("unsupported_failure"))}
	# Normal 7's schedule leaves for normal 8 within its first pass, so a frame
	# sample sees 0 then 8; the 0.1 distance window below is written only there.
	check("look_binding_runs_the_compiled_entry_and_continues", normals[0] == 0 and normals.find(8) > 0, normals)
	check("first_person_look_takes_the_optimal_placement", not in_look.is_empty() and (in_look["window"] as Vector2).is_equal_approx(Vector2(0.1, 0.1))
		and float(in_look["eye_to_anchor"]) <= 0.15, in_look)
	check("releasing_look_resets_the_camera_and_returns", normals[-1] == 0 and (camera.get("mode_zero_distance") as Vector2).is_equal_approx(window_before)
		and bool(camera_brain.get("running")), {"normals": normals, "window": camera.get("mode_zero_distance")})

func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	evidence_path = arguments[0]
	var seconds := float(arguments[1]) if arguments.size() > 1 else 30.0
	var perturb := arguments.size() > 2 and arguments[2] == "perturb"
	var look_chain := arguments.size() > 2 and arguments[2] == "look"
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
	var cameras := level.find_children("SourceCamera", "Camera3D", true, false)
	report["cameras"] = cameras.size()
	if cameras.is_empty():
		finish("the level has no SourceCamera")
		return

	# The level's own scripts.
	var previous := {}
	var perturbed := 0
	for camera in cameras:
		if perturb and camera.get("initial_framing") != null:
			for field in ["mode_zero_target_offset", "mode_zero_look_offset", "mode_zero_actor_offset"]:
				camera.set(field, camera.get(field) + Vector3(7, 7, 7))
			perturbed += 1
		previous[camera] = state_of(camera)
	report["perturbed"] = perturbed
	var elapsed := 0.0
	while elapsed < seconds:
		await physics_frame
		elapsed += 1.0 / Engine.physics_ticks_per_second
		for camera in cameras:
			if not is_instance_valid(camera) or not camera.is_inside_tree(): continue
			var now := state_of(camera)
			var before: Dictionary = previous[camera]
			for field in ["target_offset", "look_offset", "shift", "flags", "supplied_focus"]:
				if now[field] != before[field]:
					var value: Variant = now[field]
					report["changes"].append({"seconds": snappedf(elapsed, 0.01), "camera": str(level.get_path_to(camera.get_parent())),
						"field": field, "value": triple(value) if value is Vector3 else value})
			if (now["eye"] as Vector3).distance_to(before["eye"]) > 2.0:
				report["changes"].append({"seconds": snappedf(elapsed, 0.01), "camera": str(level.get_path_to(camera.get_parent())),
					"field": "eye_jump", "value": triple(now["eye"])})
			previous[camera] = now
	report["script_changes"] = report["changes"].size()

	var camera: Camera3D = SourceCamera.source_primary_camera(root)
	if camera == null or not is_instance_valid(camera.get("targeted_actor")) or camera.get("initial_framing") == null:
		finish("the level has no primary SourceCamera with a target and initial framing")
		return
	var owner := camera.get_parent() as Node3D
	var target: Node3D = camera.get("targeted_actor")
	var framing: Resource = camera.get("initial_framing")
	report["primary"] = {"camera": str(level.get_path_to(owner)), "target": str(level.get_path_to(target)), "motion_mode": int(camera.get("motion_mode"))}
	if look_chain:
		await run_look_chain(camera, owner, target)
	var failures := camera_failures()
	check("no_compiled_camera_procedure_failed", failures.is_empty(), failures)

	# The entry points, on the primary camera.
	var home := owner.global_transform
	if not bool(camera.call("source_reset_to_initial")):
		finish("the primary camera's initial framing does not reset")
		return

	# Camera_MoveTarget, MoveLookTarget, MoveShift: store, add, restore, refuse.
	var stored := bool(owner.call("source_camera_move_offset", owner, 0, 0, Vector3(1, 2, 3)))
	check("move_target_stores_in_native_axes", stored and (camera.get("mode_zero_target_offset") as Vector3).is_equal_approx(Vector3(1, 3, -2)), triple(camera.get("mode_zero_target_offset")))
	var added := bool(owner.call("source_camera_move_offset", owner, 0, 1, Vector3(0.5, 0, 0)))
	check("move_target_adds", added and (camera.get("mode_zero_target_offset") as Vector3).is_equal_approx(Vector3(1.5, 3, -2)), triple(camera.get("mode_zero_target_offset")))
	var look := bool(owner.call("source_camera_move_offset", owner, 1, 0, Vector3(0, 0, 1.5)))
	check("move_look_target_stores", look and (camera.get("mode_zero_look_offset") as Vector3).is_equal_approx(Vector3(0, 1.5, 0)) and camera.get("look_offset") == camera.get("mode_zero_look_offset"), triple(camera.get("mode_zero_look_offset")))
	var shift := bool(owner.call("source_camera_move_offset", owner, 2, 0, Vector3(0, 0, 1)))
	check("move_shift_stores", shift and (camera.get("mode_zero_actor_offset") as Vector3).is_equal_approx(Vector3(0, 1, 0)) and camera.get("actor_offset") == camera.get("mode_zero_actor_offset"), triple(camera.get("mode_zero_actor_offset")))
	var refused := not bool(owner.call("source_camera_move_offset", owner, 0, 2, Vector3(9, 9, 9)))
	check("other_mode_words_are_refused", refused and (camera.get("mode_zero_target_offset") as Vector3).is_equal_approx(Vector3(1.5, 3, -2)), triple(camera.get("mode_zero_target_offset")))
	var restored := true
	for which in 3:
		restored = bool(owner.call("source_camera_move_offset", owner, which, -1, Vector3.ZERO)) and restored
	check("mode_minus_one_restores_the_initial_vectors", restored and camera.get("mode_zero_target_offset") == framing.get("target_offset")
		and camera.get("mode_zero_look_offset") == framing.get("look_offset") and camera.get("mode_zero_actor_offset") == framing.get("actor_offset"),
		[triple(camera.get("mode_zero_target_offset")), triple(camera.get("mode_zero_look_offset")), triple(camera.get("mode_zero_actor_offset"))])

	# Camera_SetTargetPosition: flags 0x10 alone and the supplied focus.
	var point := target.global_position + Vector3(3, 1, 0)
	var supplied := bool(owner.call("source_camera_set_target_position", owner, source_point(point)))
	var geometry: Dictionary = camera.call("source_mode_zero_target_geometry")
	check("set_target_position_supplies_the_focus", supplied and int(camera.get("mode_zero_parameter_flags")) == 0x10
		and not geometry.is_empty() and (geometry["focus"] as Vector3).is_equal_approx(point),
		{"flags": int(camera.get("mode_zero_parameter_flags")), "focus": triple(geometry.get("focus", Vector3.ZERO)), "point": triple(point)})

	# Camera_SetPosition: the eye goes there, source +Y (native -Z) turns toward
	# the focus, and the supplied focus is used up.
	var place := home.origin + Vector3(0, 0.25, 0)
	var placed := bool(owner.call("source_camera_set_position", owner, source_point(place)))
	var toward := (point - place).normalized()
	check("set_position_places_and_turns_by_the_supplied_focus", placed and owner.global_position.is_equal_approx(place)
		and (-owner.global_basis.z).dot(toward) > 0.999 and not bool(camera.get("_supplied_focus_pending")),
		{"eye": triple(owner.global_position), "minus_z_dot_focus": snappedf((-owner.global_basis.z).dot(toward), 0.0001)})
	# 00545d80: parameter flag 0x10 supplies the point again on every update.
	check("flag_0x10_survives_the_placement", int(camera.get("mode_zero_parameter_flags")) == 0x10, int(camera.get("mode_zero_parameter_flags")))

	# Without a supplied focus the target's own focus is used.
	camera.call("source_reset_to_initial")
	var basis := target.global_basis.orthonormalized()
	var look_offset: Vector3 = camera.get("mode_zero_look_offset")
	if look_offset == Vector3.ZERO: look_offset = Vector3(0, 0, 0.05)
	var anchor: Vector3 = target.global_position + basis * camera.get("mode_zero_actor_offset")
	var focus := anchor + basis * look_offset
	placed = bool(owner.call("source_camera_set_position", owner, source_point(place)))
	toward = (focus - place).normalized()
	check("set_position_turns_by_the_target_focus", placed and (-owner.global_basis.z).dot(toward) > 0.999,
		{"minus_z_dot_focus": snappedf((-owner.global_basis.z).dot(toward), 0.0001)})

	# Camera_SetCameraPosition: the optimal placement.
	owner.global_transform = home
	camera.call("source_reset_to_initial")
	var orientation: Dictionary = camera.call("source_mode_zero_orientation_54")
	var solved: Dictionary = camera.call("source_compute_mode_zero_candidate", anchor, home.origin, orientation.get("orientation", Vector3.FORWARD), camera.call("source_mode_zero_vertical_limits")) if not orientation.is_empty() else {}
	var optimal := bool(owner.call("source_camera_set_optimal_position", owner))
	var eye := owner.global_position
	var window: Vector2 = camera.get("mode_zero_distance")
	var kind := "failed"
	var consistent := false
	if optimal and not solved.is_empty():
		var candidate: Vector3 = solved["position"]
		var facing := owner.global_basis.z.dot((focus - eye).normalized())
		var distance := eye.distance_to(anchor)
		if eye.is_equal_approx(candidate):
			kind = "placed at the solved candidate"
			consistent = facing > 0.999 and distance >= minf(window.x, 0.01) - 0.001 and distance <= maxf(window.y, 0.01) + 0.001
		elif eye.is_equal_approx(home.origin):
			kind = "static geometry before the candidate and no swept contact: left in place"
			consistent = owner.global_basis.is_equal_approx(home.basis)
		else:
			kind = "placed 0.02 short of the swept contact"
			var along := (candidate - home.origin).normalized()
			consistent = facing > 0.999 and (eye - home.origin).normalized().dot(along) > 0.999 and eye.distance_to(home.origin) < candidate.distance_to(home.origin)
		report["optimal"] = {"eye": triple(eye), "candidate": triple(candidate), "anchor": triple(anchor), "focus": triple(focus),
			"distance": snappedf(distance, 0.001), "window": [window.x, window.y], "plus_z_dot_focus": snappedf(facing, 0.0001)}
	report["optimal_placement"] = kind
	check("set_camera_position_takes_the_optimal_placement", optimal and consistent, kind)
	check("placement_clears_the_supplied_values", not bool(camera.get("_supplied_focus_pending")) and not bool(camera.call("source_has_eye_displacement")), "")

	owner.global_transform = home
	camera.call("source_reset_to_initial")
	finish("")
