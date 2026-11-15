extends Control
## The level's GamePlay Interfaces (GamInter.c): named overlays the level's
## scripts show, slide and animate through the Proc_GPI calls (0053ef50). The
## interfaces are this node's children in the source list order, and every
## lookup takes the first name that matches without regard to case.
##
## The frame function (00428200) draws the interfaces after the HUD, and
## neither in wide screen. An interface is drawn while it is `drawn` and no
## slide of its own is running (004469d0). The running animations are drawn
## later in the frame than the dialogue and the fade, each with its values
## from before that frame's step (00421fc0); `Animations` is that later layer.
const NativeCharacter = preload("res://addons/astrolabe/character/character.gd")
const Interface = preload("res://addons/astrolabe/ui/gameplay_interface.gd")
const TextureList = preload("res://addons/astrolabe/ui/gameplay_interface_list.gd")
const Item = preload("res://addons/astrolabe/ui/gameplay_interface_item.gd")
const TextItem = preload("res://addons/astrolabe/ui/gameplay_interface_text.gd")

## Playmo_Font2_0 and the FON text placement: the level's dialogue presentation.
@export var presentation: Resource
## Wide screen: the frame function draws the bars instead of the interfaces.
var suppressed: bool = false: set = set_suppressed
## Running animations in the order they started (the list at 0x0074b2d0).
var _animations: Array[Dictionary] = []
var _stale: bool = true
@onready var _overlay: Control = $Animations

func _ready() -> void:
    for gpi in _interfaces():
        for item in gpi.texts(): item.place(presentation)
    _refresh()

func set_suppressed(value: bool) -> void:
    suppressed = value
    _stale = true

func _interfaces() -> Array[Interface]:
    var interfaces: Array[Interface] = []
    for child in get_children():
        if child is Interface: interfaces.append(child)
    return interfaces

## 00445a00: the first interface with that name, or null.
func source_interface(interface_name: String) -> Interface:
    for gpi in _interfaces():
        if gpi.source_name.nocasecmp_to(interface_name) == 0: return gpi
    return null

func _list(interface_name: String, list_name: String) -> TextureList:
    var gpi := source_interface(interface_name)
    return gpi.source_list(list_name) if gpi != null else null

## Proc_GPI_SetDraw (00446ac0). The source reads the low byte of the operand.
func source_set_draw(interface_name: String, drawn: Variant) -> bool:
    var gpi := source_interface(interface_name)
    if gpi == null: return false
    var value := (NativeCharacter.source_scalar_word(drawn) & 0xff) != 0
    if gpi.slide_present and gpi.drawn != value: gpi.swap_slide()
    # Hiding frees the interface's animations without toggling what they
    # hold: a list stays hidden, a slide stays busy (00422a70).
    if not value: _cancel(gpi)
    gpi.drawn = value
    _stale = true
    return true

## Func_GPI_IsDrawn (00447000).
func source_is_drawn(interface_name: String) -> Variant:
    var gpi := source_interface(interface_name)
    return gpi.drawn if gpi != null else null

## Proc_GPI_SetImage (00446a20). A name the list lacks leaves it drawing
## nothing; only the interface and the list are dereferenced.
func source_set_image(interface_name: String, list_name: String, item_name: String) -> bool:
    var list := _list(interface_name, list_name)
    if list == null: return false
    list.set_current(list.source_item(item_name))
    _stale = true
    return true

## Proc_GPI_MovingUV (00447190, 00422680): `to` becomes the list's image, and
## until the time is up the list's place is taken by `from`'s texture, its UV
## window moving evenly from `from`'s to `to`'s. The rectangle follows the
## window through `from`'s pixels-per-UV scale, rounded to whole pixels.
func source_moving_uv(interface_name: String, list_name: String, from_name: String, to_name: String, milliseconds: Variant) -> bool:
    var gpi := source_interface(interface_name)
    var list := gpi.source_list(list_name) if gpi != null else null
    if list == null: return false
    var from := list.source_item(from_name)
    var to := list.source_item(to_name)
    if from == null or to == null: return false
    list.set_current(to)
    list.shown = false
    var total := NativeCharacter.source_scalar_word(milliseconds)
    var edges := from.source_edges()
    var uv := from.source_uv()
    var to_edges := to.source_edges()
    var to_uv := to.source_uv()
    var scale := Vector2(_quotient(edges[2] - edges[0], uv[2] - uv[0]), _quotient(edges[3] - edges[1], uv[3] - uv[1]))
    # 00422680 takes `to`'s scale when `from`'s is zero or not a number.
    if scale.x == 0.0 or is_nan(scale.x): scale.x = _quotient(to_edges[2] - to_edges[0], to_uv[2] - to_uv[0])
    if scale.y == 0.0 or is_nan(scale.y): scale.y = _quotient(to_edges[3] - to_edges[1], to_uv[3] - to_uv[1])
    var rates := PackedFloat32Array()
    for index in 4: rates.append(_quotient(to_uv[index] - uv[index], float(total)))
    _animations.append({
        "kind": &"moving_uv", "owner": gpi, "flag": list, "property": &"shown",
        "texture": from.source_image(), "edges": edges, "uv": uv.duplicate(), "angle": 0.0,
        "start_uv": uv, "rates": rates, "scale": scale,
        "origin": Vector2(edges[2] - scale.x * uv[2], edges[3] - scale.y * uv[3]),
        "total": float(total), "remaining": float(total),
    })
    _stale = true
    return true

## Proc_GPI_Rotation (00447270, 00422970): the image is left at `angle`
## radians. With a time, the list's place is taken until then by the image's
## whole texture turning evenly from its old angle.
func source_rotation(interface_name: String, list_name: String, item_name: String, angle: Variant, milliseconds: Variant) -> bool:
    var gpi := source_interface(interface_name)
    var list := gpi.source_list(list_name) if gpi != null else null
    if list == null: return false
    var item := list.source_item(item_name)
    if item == null: return false
    var target := _real(angle)
    var total := NativeCharacter.source_scalar_word(milliseconds)
    if total != 0:
        list.shown = false
        var from := item.source_rotation
        _animations.append({
            "kind": &"rotation", "owner": gpi, "flag": list, "property": &"shown",
            "texture": item.source_image(), "edges": item.source_edges(),
            "uv": PackedFloat32Array([0.0, 0.0, 1.0, 1.0]), "angle": from,
            "rate": _quotient(target - from, float(total)), "remaining": float(total),
        })
    item.source_rotation = target
    _stale = true
    return true

## Proc_GPI_SetTextNumber (_itoa, then 00447300): the operand word as a
## signed decimal number.
func source_set_text_number(interface_name: String, text_name: String, number: Variant) -> bool:
    var word := NativeCharacter.source_scalar_word(number)
    return source_set_text(interface_name, text_name, str(word - 0x100000000 if word >= 0x80000000 else word))

## Proc_GPI_SetText (00447300).
func source_set_text(interface_name: String, text_name: String, value: String) -> bool:
    var gpi := source_interface(interface_name)
    var item := gpi.source_text(text_name) if gpi != null else null
    if item == null: return false
    item.text = value
    item.place(presentation)
    return true

## Proc_GPI_SlideGamePlayInterface (00446b80). Ignored while a slide runs.
## Otherwise every list's current image slides, by its whole texture, from
## its rectangle plus the slide offset to its rectangle plus the target. The
## first of them toggles `drawn` and holds the slide busy until it ends; the
## offset and the target then change places, so the next slide runs back.
func source_slide(interface_name: String) -> bool:
    var gpi := source_interface(interface_name)
    if gpi == null or not gpi.slide_present: return false
    if gpi.slide_busy: return true
    var first := true
    var total := float(gpi.slide_milliseconds)
    for list in gpi.texture_lists():
        var item := list.current_item()
        if item == null: continue
        var edges := item.source_edges()
        var start := PackedFloat32Array([edges[0] + gpi.slide_offset.x, edges[1] + gpi.slide_offset.y, edges[2] + gpi.slide_offset.x, edges[3] + gpi.slide_offset.y])
        var animation := {
            "kind": &"slide", "owner": gpi, "flag": null, "property": &"",
            "texture": item.source_image(), "edges": start,
            "uv": PackedFloat32Array([0.0, 0.0, 1.0, 1.0]), "angle": 0.0,
            "rate": Vector2(_quotient(gpi.slide_target.x + edges[0] - start[0], total), _quotient(gpi.slide_target.y + edges[1] - start[1], total)),
            "remaining": total,
        }
        if first:
            first = false
            gpi.drawn = not gpi.drawn
            gpi.slide_busy = true
            animation["flag"] = gpi
            animation["property"] = &"slide_busy"
        _animations.append(animation)
    gpi.swap_slide()
    _stale = true
    return true

## The raw operand word read as a real, as the callee's float parameter.
static func _real(value: Variant) -> float:
    if typeof(value) == TYPE_FLOAT: return float(PackedFloat32Array([value])[0])
    var bytes := PackedByteArray()
    bytes.resize(4)
    bytes.encode_u32(0, NativeCharacter.source_scalar_word(value))
    return bytes.decode_float(0)

## Single-precision division; the source divides by zero without a check.
static func _quotient(dividend: float, divisor: float) -> float:
    if divisor == 0.0:
        if dividend == 0.0 or is_nan(dividend): return NAN
        return INF if dividend > 0.0 else -INF
    return float(PackedFloat32Array([dividend / divisor])[0])

## 00422a70: frees the interface's animations, leaving their flags alone.
func _cancel(gpi: Interface) -> void:
    var kept: Array[Dictionary] = []
    for animation in _animations:
        if animation["owner"] != gpi: kept.append(animation)
    _animations = kept

func _refresh() -> void:
    for gpi in _interfaces():
        gpi.visible = gpi.drawn and not gpi.slide_busy and not suppressed
        for list in gpi.texture_lists(): list.refresh()

## The source steps the animations once per drawn frame by the frame's
## milliseconds (00428200); a paused tree neither draws nor steps them.
func _process(delta: float) -> void:
    # What the interface draw of this frame sees: the calls made since the
    # last frame, and the animations that ended in it.
    if _stale:
        _stale = false
        _refresh()
    if _animations.is_empty():
        if _overlay.visible:
            _overlay.call("show_frames", [])
            _overlay.hide()
        return
    var elapsed := delta * 1000.0
    var frames: Array[Dictionary] = []
    var kept: Array[Dictionary] = []
    for animation in _animations:
        frames.append({"texture": animation["texture"], "edges": animation["edges"].duplicate(), "uv": animation["uv"].duplicate(), "angle": animation["angle"]})
        _step(animation, elapsed)
        if animation["remaining"] > elapsed:
            animation["remaining"] -= elapsed
            kept.append(animation)
            continue
        var flag: Object = animation["flag"]
        if flag != null: flag.set(animation["property"], not flag.get(animation["property"]))
        _stale = true
    _animations = kept
    _overlay.show()
    _overlay.call("show_frames", frames)

## One case of 00421fc0, after the draw.
func _step(animation: Dictionary, elapsed: float) -> void:
    var edges: PackedFloat32Array = animation["edges"]
    match animation["kind"]:
        &"slide":
            var rate: Vector2 = animation["rate"]
            edges[0] += rate.x * elapsed
            edges[1] += rate.y * elapsed
            edges[2] += rate.x * elapsed
            edges[3] += rate.y * elapsed
        &"rotation":
            animation["angle"] = float(PackedFloat32Array([animation["angle"] + animation["rate"] * elapsed])[0])
        &"moving_uv":
            # The window where the time already run puts it; the rectangle
            # that window maps to, to the nearest pixel; the window again
            # from that rectangle.
            var run: float = animation["total"] - animation["remaining"]
            var start: PackedFloat32Array = animation["start_uv"]
            var rates: PackedFloat32Array = animation["rates"]
            var scale: Vector2 = animation["scale"]
            var origin: Vector2 = animation["origin"]
            var uv: PackedFloat32Array = animation["uv"]
            for index in 4:
                var horizontal := index % 2 == 0
                var factor := scale.x if horizontal else scale.y
                var base := origin.x if horizontal else origin.y
                edges[index] = round((start[index] + rates[index] * run) * factor + base)
                uv[index] = (edges[index] - base) / factor
