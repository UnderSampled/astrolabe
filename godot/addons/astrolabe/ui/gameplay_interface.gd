extends Control
## One GamePlay Interface (GamInter.c, a 0xf4-byte record): texture lists,
## then text items, as children in the order the source walks and draws them.
const TextureList = preload("res://addons/astrolabe/ui/gameplay_interface_list.gd")
const TextItem = preload("res://addons/astrolabe/ui/gameplay_interface_text.gd")

## The name the level scripts use; lookups ignore case (00445a00).
@export var source_name: String = ""
## Source +0xc8: the per-frame draw (004469d0) shows the interface while set.
@export var drawn: bool = false
@export_group("Slide", "slide_")
## Whether the interface has a slide block (source +0xcc). Sliding an
## interface without one dereferences null in the source.
@export var slide_present: bool = false
## Added to every current image's rectangle where the next slide starts.
@export var slide_offset: Vector2
## Added to it where that slide ends. A slide, and a SetDraw that changes
## `drawn`, swap the two.
@export var slide_target: Vector2
@export var slide_milliseconds: int = 0
## A slide is running: the interface is not drawn and slide requests are
## ignored (source block +0x14).
@export var slide_busy: bool = false

## 004457e0: the first texture list with that name, or null.
func source_list(list_name: String) -> TextureList:
    for list in texture_lists():
        if list.source_name.nocasecmp_to(list_name) == 0: return list
    return null

## 00445830: the first text item with that name, or null.
func source_text(text_name: String) -> TextItem:
    for item in texts():
        if item.source_name.nocasecmp_to(text_name) == 0: return item
    return null

func texture_lists() -> Array[TextureList]:
    var lists: Array[TextureList] = []
    for child in get_children():
        if child is TextureList: lists.append(child)
    return lists

func texts() -> Array[TextItem]:
    var items: Array[TextItem] = []
    for child in get_children():
        if child is TextItem: items.append(child)
    return items

func swap_slide() -> void:
    var offset := slide_offset
    slide_offset = slide_target
    slide_target = offset
