extends Node
## Smoke check: ASTROLABE_SMOKE=new starts a New Game from the main menu (or the
## level named by ASTROLABE_START_LEVEL) and exits 0 once the level is playable,
## or 1 after ASTROLABE_SMOKE_TIMEOUT_MS (a minute by default).
##
## ASTROLABE_SMOKE_SECONDS=N keeps the level running for N seconds of game time
## after it becomes playable, then prints one SMOKE_REPORT JSON line: what the
## Brains and the main actor did, for tools/level_smoke.py. It still exits 0;
## the report is evidence about the level, not a verdict.
var _timeout_ms := 60000
var _run_seconds := 0.0
var _started := 0
var _playable_ms := -1
var _elapsed := 0.0
var _start_position := Vector3.ZERO
var _lowest := INF

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_started = Time.get_ticks_msec()
	if OS.get_environment("ASTROLABE_SMOKE_TIMEOUT_MS").is_valid_int():
		_timeout_ms = int(OS.get_environment("ASTROLABE_SMOKE_TIMEOUT_MS"))
	if OS.get_environment("ASTROLABE_SMOKE_SECONDS").is_valid_float():
		_run_seconds = float(OS.get_environment("ASTROLABE_SMOKE_SECONDS"))

func _physics_process(delta: float) -> void:
	if _playable_ms < 0: return
	_elapsed += delta
	var scene := get_tree().current_scene
	var actor := scene.get("actor") as Node3D if scene != null else null
	if is_instance_valid(actor): _lowest = minf(_lowest, actor.global_position.y)
	if _elapsed >= _run_seconds:
		_report(scene)
		get_tree().quit(0)

func _process(_delta: float) -> void:
	if _playable_ms >= 0: return
	var scene := get_tree().current_scene
	if scene != null and bool(scene.get("ready_to_play")):
		_playable_ms = Time.get_ticks_msec() - _started
		print("SMOKE playable ", _playable_ms, " ms in ", scene.get("level_path"))
		var actor := scene.get("actor") as Node3D
		if is_instance_valid(actor): _start_position = actor.global_position
		if _run_seconds <= 0.0: get_tree().quit(0)
	elif Time.get_ticks_msec() - _started > _timeout_ms:
		print("SMOKE stalled after ", _timeout_ms, " ms, scene ", scene.name if scene != null else "none",
			", stage ", scene.get("loading_stage") if scene != null else "")
		get_tree().quit(1)

func _report(scene: Node) -> void:
	var level := scene.get("level") as Node if scene != null else null
	var actor := scene.get("actor") as Node3D if scene != null else null
	var report := {"level_path": str(scene.get("level_path")) if scene != null else "", "playable_ms": _playable_ms,
		"seconds": _elapsed, "ready_to_play": scene != null and bool(scene.get("ready_to_play")),
		"stage": str(scene.get("loading_stage")) if scene != null else ""}
	if is_instance_valid(level):
		var brains := level.find_children("Brain", "Node", true, false)
		var running := 0
		var failed: Array = []
		for brain in brains:
			if bool(brain.get("running")): running += 1
			var failure := str(brain.get("unsupported_failure"))
			if not failure.is_empty():
				failed.append({"actor": str(level.get_path_to(brain.get_parent())), "model": str(brain.get("source_model_path")), "failure": failure.left(200)})
		report["brains"] = brains.size()
		report["brains_running"] = running
		report["brains_failed"] = failed.size()
		report["failures"] = failed.slice(0, 20)
	if is_instance_valid(actor):
		var brain := actor.get_node_or_null("Brain")
		report["main_actor"] = {"start": _vector(_start_position), "end": _vector(actor.global_position),
			"lowest_y": _lowest, "on_floor": actor.is_on_floor() if actor is CharacterBody3D else false,
			"normal": int(brain.get("current_normal")) if brain != null else -1,
			"reflex": int(brain.get("current_reflex")) if brain != null else -1,
			"brain_running": brain != null and bool(brain.get("running")),
			"brain_failure": str(brain.get("unsupported_failure")) if brain != null else "no Brain"}
	var camera := get_viewport().get_camera_3d()
	report["camera"] = str(camera.name) if camera != null else ""
	print("SMOKE_REPORT ", JSON.stringify(report))

func _vector(value: Vector3) -> Array:
	return [snappedf(value.x, 0.01), snappedf(value.y, 0.01), snappedf(value.z, 0.01)]
