extends SceneTree
## Developer start (ASTROLABE_START_LEVEL) -> the level's own AI writing the map
## state. Watches the level's map state for SECONDS of play and reports every
## change (Map_vSetDestination, Map_vResetDestination, Map_vEnableObject,
## Proc_ActivateEpoque sites that the level's scripts reach by themselves), then
## checks that the session's level-change snapshot carries the state.
## usage: godot --path godot --headless --script res://tests/map_state_probe.gd -- OUT.json [SECONDS]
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
	print("MAP_STATE_PROBE ", JSON.stringify({"outcome": report["outcome"], "message": message, "failed": failed, "changes": report["changes"]}))
	quit(0 if report["outcome"] == "passed" else 1)

func check(name: String, passed: bool, detail: Variant) -> void:
	report["checks"].append({"name": name, "passed": passed, "detail": detail})

func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	evidence_path = arguments[0]
	var seconds := float(arguments[1]) if arguments.size() > 1 else 90.0
	root.size = Vector2i(1024, 768)
	var menu := (load("res://game/bootstrap.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	current_scene = menu
	var deadline := Time.get_ticks_msec() + 120000
	while (current_scene == null or current_scene == menu or not bool(current_scene.get("ready_to_play"))) and Time.get_ticks_msec() < deadline:
		await process_frame
	game = current_scene
	if game == null or game == menu or not bool(game.get("ready_to_play")):
		finish("the developer start did not reach play within 120 seconds")
		return
	report["level"] = str(game.get("level_path"))
	var level: Node = game.get("level")
	var state: Resource = level.get_meta("source_map_state", null) as Resource
	if state == null:
		finish("the level has no map state")
		return
	var initial: Dictionary = state.call("capture_snapshot")
	report["initial"] = {"destinations": initial["destinations"], "epoques": initial["epoques"], "objects_enabled": initial["objects"].count(1)}
	check("initial_state_is_the_fix_load_reset", initial["destinations"].count(-2) == 10 and initial["epoques"] == [1, 0, 0, 0] and int(initial["objects"][0]) == 1, report["initial"])
	var previous := initial
	var elapsed := 0.0
	while elapsed < seconds:
		await physics_frame
		elapsed += 1.0 / Engine.physics_ticks_per_second
		var current: Dictionary = state.call("capture_snapshot")
		if current != previous:
			var flags := []
			for index in current["objects"].size():
				if current["objects"][index] != previous["objects"][index]: flags.append([index, current["objects"][index]])
			report["changes"].append({"seconds": snappedf(elapsed, 0.1), "destinations": current["destinations"], "epoques": current["epoques"], "objects": flags})
			previous = current
	var failures := []
	for brain in level.find_children("Brain", "Node", true, false):
		var failure := str(brain.get("unsupported_failure"))
		if failure.contains("map state"): failures.append({"model": str(brain.get("source_model_path")), "failure": failure.left(160)})
	check("no_brain_failed_on_the_map_state", failures.is_empty(), failures)
	check("the_level_ai_changed_the_map_state", not report["changes"].is_empty(), report["changes"].size())
	# The level-change snapshot holds the state and a fresh copy accepts it.
	var carried: Dictionary = game.call("_capture_transition_state")
	var snapshot: Variant = carried.get("player", {}).get("map")
	var fresh: Resource = load("res://generated/hype/shared/map/state.tres").call("clone_for_scene")
	var applied := str(fresh.call("apply_snapshot", snapshot)) if snapshot != null else "no map snapshot"
	check("level_change_snapshot_carries_the_state", snapshot == previous and applied.is_empty() and fresh.call("capture_snapshot") == previous, {"applied": applied})
	finish("")
