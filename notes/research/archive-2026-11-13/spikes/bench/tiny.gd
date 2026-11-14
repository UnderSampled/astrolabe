extends SceneTree
func _init() -> void:
	print("start")
	var cs = load("res://CsCaller.cs").new()
	print("cs loaded ", cs)
	quit()
