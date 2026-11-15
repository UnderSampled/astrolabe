extends Label
## A GamePlay Interface text item (GamInter.c, a 0x11c-byte record): a short
## string drawn centred on a point. The Label's text is the 64-byte source
## buffer that Proc_GPI_SetText and SetTextNumber overwrite (00447300).

## The name the level scripts use; lookups ignore case (00445830).
@export var source_name: String = ""
## Centre in 640x480 units (XYCenterPosition, source +0x108).
@export var center: Vector2

## 00446890 draws the string through FON_fn_vDrawText at
## (x * 9 / W - 4.5, 3.375 - y * 9 / W), centred on both axes, where W is the
## device width. This places it for the 640-wide layout the canvas keeps.
func place(style: Resource) -> void:
    if style == null or style.font == null: return
    var font: FontFile = style.font
    var font_size: int = style.FONT_SIZE
    var x := float(PackedFloat32Array([center.x * style.SOURCE_CALIBRATION - 4.5])[0])
    var y := float(PackedFloat32Array([3.375 - center.y * style.SOURCE_CALIBRATION])[0])
    # FON's text height is the space glyph's signed half-height, and it
    # projects each glyph from its centre (005bb730); the FontFile holds both.
    var space := font.get_glyph_index(font_size, 32, 0)
    var half_space_height := font.get_glyph_size(0, Vector2i(font_size, 0), space).y * 0.5
    var origin := Vector2((x + 4.65) * style.SOURCE_SCALE, (3.49 - y) * style.SOURCE_SCALE + half_space_height - font.get_ascent(font_size))
    position = origin + Vector2(style.span_origin(text, 0.0), 0.0) + style.line_origin(text, Vector2i(1, 1), Vector2.ZERO)
