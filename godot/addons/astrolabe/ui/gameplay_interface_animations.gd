extends Control
## The running GamePlay Interface animations of one frame, drawn as the
## source's quad draw does (0047abb0): the four corners in the order top-left,
## top-right, bottom-right, bottom-left of the image. A quad with an angle is
## turned about its centre and also mirrored top to bottom; one without is not.
var _frames: Array[Dictionary] = []

func show_frames(frames: Array) -> void:
    _frames.assign(frames)
    queue_redraw()

func _draw() -> void:
    for frame in _frames:
        var image: Texture2D = frame["texture"]
        var edges: PackedFloat32Array = frame["edges"]
        var uv: PackedFloat32Array = frame["uv"]
        var angle: float = frame["angle"]
        if image == null or not (is_finite(edges[0]) and is_finite(edges[1]) and is_finite(edges[2]) and is_finite(edges[3]) and is_finite(angle)):
            continue
        var corners := PackedVector2Array([Vector2(edges[0], edges[1]), Vector2(edges[2], edges[1]), Vector2(edges[2], edges[3]), Vector2(edges[0], edges[3])])
        if angle != 0.0:
            var half := Vector2(edges[2] - edges[0], edges[3] - edges[1]) * 0.5
            var middle := Vector2(edges[0], edges[1]) + half
            var across := Vector2(cos(angle), sin(angle)) * half.x
            var along := Vector2(sin(angle), -cos(angle)) * half.y
            corners = PackedVector2Array([middle - across - along, middle + across - along, middle + across + along, middle - across + along])
        draw_primitive(corners, PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), PackedVector2Array([Vector2(uv[0], uv[1]), Vector2(uv[2], uv[1]), Vector2(uv[2], uv[3]), Vector2(uv[0], uv[3])]), image)
