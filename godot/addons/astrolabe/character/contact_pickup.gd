extends RefCounted
## Spatial primitives used by the compiled dropped-item contact predicate.
## Actors and the resolved picking center are ordinary Godot references/values.
## Source AI retains eligibility, grant, waits, transparency and KillSelf.
## Godot's deterministic inverse is a candidate adaptation: the original ISO
## helper reads an uninitialized destination flag before selecting scale logic.
## Static call structure alone does not establish original numeric equivalence.

static func distance_z(receiver: Node3D, target: Node3D) -> float:
    var local := _target_local_delta(receiver, target)
    # Source Z is Godot Y. The original wrapper negates nonpositive results.
    return -local.y if local.y <= 0.0 else local.y

## Func_DistanceXToPerso and YToPerso (00537920, 005379a0): one target-local
## axis, absolute. Source X is Godot X; source Y is Godot -Z.
static func distance_x(receiver: Node3D, target: Node3D) -> float:
    return absf(_target_local_delta(receiver, target).x)

static func distance_y(receiver: Node3D, target: Node3D) -> float:
    return absf(_target_local_delta(receiver, target).z)

static func distance_xy(receiver: Node3D, target: Node3D) -> float:
    var local := _target_local_delta(receiver, target)
    var distance := Vector2(local.x, local.z).length()
    return -distance if distance <= 0.0 else distance

static func relative_z(receiver: Node3D, target: Node3D) -> float:
    # This query reverses the distance helpers' local-frame owner and retains
    # the signed result. Source Z maps to Godot Y.
    return PackedFloat32Array([_target_local_delta(target, receiver).y])[0]

## reference_center is the world position of the first indexed sphere center
## in the receiver's picking bounds; use its origin only when bounds are absent.
## Binding that named center belongs to the exporter, not a runtime mesh parser.
static func is_above(receiver: Node3D, point: Vector3, threshold: float, reference_center: Vector3) -> bool:
    assert(is_instance_valid(receiver) and receiver.is_inside_tree())
    var local := receiver.global_basis.inverse() * (point - reference_center)
    if not local.y > 0.0:
        return false
    return local.y >= threshold if threshold >= 0.0 else local.y < -threshold

## Cond_IsAtLeftOfPerso to Cond_IsBelowPerso (94 to 99, 00534fc0): the point
## relative to the receiver's centre on one source-local axis. axis 0 is source
## X (left is positive), 1 source Y (behind is positive), 2 source Z (above is
## positive). On the positive side the displacement must be above zero and at
## least the threshold; a negative threshold instead asks for less than its
## magnitude. The negative side mirrors both tests.
static func is_beside(receiver: Node3D, point: Vector3, threshold: float, reference_center: Vector3, axis: int, positive: bool) -> bool:
    assert(is_instance_valid(receiver) and receiver.is_inside_tree())
    var local := receiver.global_basis.inverse() * (point - reference_center)
    var relative := local.x if axis == 0 else (-local.z if axis == 1 else local.y)
    if positive:
        if not relative > 0.0:
            return false
        return relative >= threshold if threshold >= 0.0 else relative < -threshold
    if relative >= 0.0:
        return false
    return relative <= -threshold if threshold >= 0.0 else relative > threshold

static func _target_local_delta(receiver: Node3D, target: Node3D) -> Vector3:
    assert(is_instance_valid(receiver) and receiver.is_inside_tree())
    assert(is_instance_valid(target) and target.is_inside_tree())
    return target.global_basis.inverse() * (receiver.global_position - target.global_position)
