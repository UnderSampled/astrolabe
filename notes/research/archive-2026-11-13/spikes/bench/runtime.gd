extends Node3D
var counter: int = 0
var dsg_47: float = 1.5
signal tick
func source_position() -> Vector3:
	return position
func request_action(a: int, b: bool) -> bool:
	counter += a
	return b
