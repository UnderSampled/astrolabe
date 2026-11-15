extends TextureRect
## One image of a GamePlay Interface texture list (GamInter.c, a 0xf0-byte
## record). The node's rectangle is the source rectangle in 640x480 units, and
## the texture's region with the two flips is the source UV window.

## The name the level scripts use; lookups ignore case (00445880).
@export var source_name: String = ""
## The UV window runs bottom to top: the vertical flip the image has at rest.
@export var source_flip_v: bool = false
## Source +0xec, radians: where Proc_GPI_Rotation leaves the image. The quad
## draw (0047abb0) turns the image about its centre and, for any angle other
## than zero, also mirrors it top to bottom.
@export var source_rotation: float = 0.0: set = set_source_rotation

func _ready() -> void:
    set_source_rotation(source_rotation)

func set_source_rotation(value: float) -> void:
    source_rotation = value
    pivot_offset = size * 0.5
    rotation = value
    flip_v = source_flip_v != (value != 0.0)

## What the animations draw: the material's whole texture.
func source_image() -> Texture2D:
    var atlas := texture as AtlasTexture
    return atlas.atlas if atlas != null else texture

## Left, top, right and bottom in 640x480 units.
func source_edges() -> PackedFloat32Array:
    return PackedFloat32Array([position.x, position.y, position.x + size.x, position.y + size.y])

## u and v of the left, top, right and bottom edges, from the image's top-left.
func source_uv() -> PackedFloat32Array:
    var window := Rect2(0.0, 0.0, 1.0, 1.0)
    var atlas := texture as AtlasTexture
    if atlas != null and atlas.atlas != null:
        var extent := atlas.atlas.get_size()
        window = Rect2(atlas.region.position / extent, atlas.region.size / extent)
    var edges := PackedFloat32Array([window.position.x, window.position.y, window.end.x, window.end.y])
    if flip_h:
        edges[0] = window.end.x
        edges[2] = window.position.x
    if source_flip_v:
        edges[1] = window.end.y
        edges[3] = window.position.y
    return edges
