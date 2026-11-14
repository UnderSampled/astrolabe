extends RefCounted
## Compiles a level's generated scripts on a dedicated thread before its
## threaded scene load.
##
## In Godot 4.7, a load requested from a WorkerThreadPool task runs as a new
## pool task. Compiling a script inside the threaded scene load therefore
## resolves its preloads on other pool threads while GDScriptCache holds its
## mutex, and two such compiles can wait on each other for good: the level
## load stalls (route runs under CPU load: progress frozen for minutes).
## Loads from a plain Thread run inline on that thread, so compiling here is
## single-threaded; the scene load then finds every script already cached.
const ROOTS := ["res://generated/hype/shared/"]

var done := 0
var total := 0
var _thread: Thread
## GDScriptCache does not own compiled scripts: keep them alive until the
## scene load has taken its own references.
var _scripts: Array[Resource] = []

func start(level_path: String) -> void:
	var paths := PackedStringArray()
	_collect(level_path.get_base_dir() + "/", paths)
	for root in ROOTS: _collect(root, paths)
	total = paths.size()
	_thread = Thread.new()
	_thread.start(_compile.bind(paths))

func finished() -> bool:
	return _thread == null or not _thread.is_alive()

## Joins the thread; call once finished() is true.
func complete() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null

func release() -> void:
	_scripts.clear()

func _compile(paths: PackedStringArray) -> void:
	var compiled: Array[Resource] = []
	var started := Time.get_ticks_usec()
	var ai_usec := 0
	var ai_files := 0
	for path in paths:
		var before := Time.get_ticks_usec()
		var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
		if script != null: compiled.append(script)
		if path.contains("/ai/"):
			ai_usec += Time.get_ticks_usec() - before
			ai_files += 1
		done += 1
	_scripts = compiled
	# SPIKE timing (C# backend comparison).
	print("WARMUP ", JSON.stringify({"files": paths.size(), "ms": (Time.get_ticks_usec() - started) / 1000.0, "ai_files": ai_files, "ai_ms": ai_usec / 1000.0}))

static func _collect(directory: String, paths: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(directory):
		# SPIKE: the C# backend binds AI models to C# classes; their GDScript twins are unused.
		if file.ends_with(".gd") and not directory.contains("/ai/models/"): paths.append(directory + file)
	for child in DirAccess.get_directories_at(directory):
		_collect(directory + child + "/", paths)
