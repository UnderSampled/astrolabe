extends SceneTree
func _init() -> void:
	var rt = load("res://runtime.gd").new()
	root.add_child(rt)
	var gd = load("res://gd_caller.gd").new()
	root.add_child(gd)
	var cs = load("res://CsCaller.cs").new()
	root.add_child(cs)
	var n := 1000000
	for rep in 3:
		print("gd ", gd.run(rt, n))
		print("cs ", cs.Run(rt, n))
	# await/coroutine resume cost: 1000 waiters resumed 1000 times
	var w := 1000
	for k in w:
		gd.await_loop(1000)
		cs.AwaitLoop(1000)
	var t := Time.get_ticks_usec()
	for i in 1000: gd.tick.emit()
	print("gd_resume_us_each ", float(Time.get_ticks_usec() - t) / (1000.0 * w))
	t = Time.get_ticks_usec()
	for i in 1000: cs.emit_signal("Tick")
	print("cs_resume_us_each ", float(Time.get_ticks_usec() - t) / (1000.0 * w))
	quit()
