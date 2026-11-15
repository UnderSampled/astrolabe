extends Control
## A GamePlay Interface texture list (GamInter.c, a 0xe8-byte record): it
## shows one of its images at a time. The images are its children, in the
## order the source walks them.
const Item = preload("res://addons/astrolabe/ui/gameplay_interface_item.gd")

## The name the level scripts use; lookups ignore case (004457e0).
@export var source_name: String = ""
## Source +0xc8. An animation that draws in the list's place clears it and
## toggles it when it ends (00421fc0).
@export var shown: bool = true
## The image the list draws (source +0xcc); empty for none.
@export var current: NodePath

func _ready() -> void:
    refresh()

## 00445880: the first image with that name, or null.
func source_item(item_name: String) -> Item:
    for child in get_children():
        var item := child as Item
        if item != null and item.source_name.nocasecmp_to(item_name) == 0: return item
    return null

func current_item() -> Item:
    if current.is_empty(): return null
    return get_node_or_null(current) as Item

func set_current(item: Item) -> void:
    current = get_path_to(item) if item != null else NodePath()

## Shows what the per-frame draw (00446890) draws for this list.
func refresh() -> void:
    var selected := current_item()
    for child in get_children():
        if child is Item: child.visible = shown and child == selected
