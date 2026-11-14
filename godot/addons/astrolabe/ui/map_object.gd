extends Resource
## One of the hundred Fix map objects. An AI call names an object by its place
## in the table; `enabled` is the word Map_vEnableObject stores.
## The authored line's first number; it equals the table index where authored.
@export var kind: int = 0
## The level the object belongs to.
@export var level_name: String = ""
@export var position: Vector2i = Vector2i.ZERO
@export var has_icon: bool = false
@export var enabled: bool = false
## The epoque number (0 to 3) of the object's level.
@export var epoque: int = 0
## A sector name of that level, or "NULL".
@export var label: String = ""
