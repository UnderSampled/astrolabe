extends Node
signal tick
func run(rt: Node, n: int) -> Dictionary:
	var out := {}
	var t := Time.get_ticks_usec()
	var acc := 0.0
	for i in n:
		acc += rt.source_position().x
		rt.request_action(1, true)
	out["gd_call_us_per_2calls"] = float(Time.get_ticks_usec() - t) / n
	t = Time.get_ticks_usec()
	for i in n:
		acc += float(rt.get("dsg_47"))
	out["gd_get_us"] = float(Time.get_ticks_usec() - t) / n
	t = Time.get_ticks_usec()
	for i in n:
		acc += rt.dsg_47
	out["gd_prop_us"] = float(Time.get_ticks_usec() - t) / n
	return out
func await_loop(n: int) -> void:
	for i in n:
		await tick
