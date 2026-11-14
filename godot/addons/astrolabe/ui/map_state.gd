extends Resource
## The map screen's state: Fix memory in the source, shared by every level and
## saved with the game (004164d0 registers the object flags, the destination
## words and the epoque words). The level root owns a copy as its
## `source_map_state` metadata; the session carries it across level changes.
const SNAPSHOT = preload("res://addons/astrolabe/character/snapshot_values.gd")
const EMPTY := -2
## A hundred map_object.gd Resources in table order.
@export var objects: Array[Resource] = []
## Ten slots holding a map-object id, or -2 when empty.
@export var destinations: PackedInt32Array = PackedInt32Array([-2, -2, -2, -2, -2, -2, -2, -2, -2, -2])
## Four words indexed by epoque number (0 or 1).
@export var epoques: PackedInt32Array = PackedInt32Array([1, 0, 0, 0])

## The AI handlers pass each evaluated word as it is: a real operand's bits,
## not its rounded value. Null when the value is not a number.
static func _word(value: Variant) -> Variant:
    if typeof(value) == TYPE_FLOAT:
        var payload := PackedByteArray()
        payload.resize(4)
        payload.encode_float(0, float(value))
        return payload.decode_s32(0)
    if typeof(value) not in [TYPE_INT, TYPE_BOOL]: return null
    var word := int(value) & 0xffffffff
    return word - 0x100000000 if word >= 0x80000000 else word

func clone_for_scene() -> Resource:
    var state: Resource = duplicate(false)
    var owned: Array[Resource] = []
    for object in objects:
        var copy: Resource = object.duplicate(false)
        copy.resource_local_to_scene = true
        owned.append(copy)
    state.objects = owned
    state.destinations = destinations.duplicate()
    state.epoques = epoques.duplicate()
    state.resource_local_to_scene = true
    return state

## Map_vEnableObject (00545c70 -> 00416260): ids of 100 and above do nothing;
## the flag is the low byte of the second operand. A negative id would index
## before the source table, so it is refused (false), like a non-number.
func enable_object(object: Variant, value: Variant) -> bool:
    var index: Variant = _word(object)
    var flag: Variant = _word(value)
    if index == null or flag == null: return false
    if index >= 100: return true
    if index < 0 or index >= objects.size(): return false
    objects[index].enabled = (flag & 0xff) != 0
    emit_changed()
    return true

## Map_vSetDestination (00545cc0 -> 00416280): an id already in a slot is left
## alone; otherwise it takes the first empty slot and is dropped when none is.
## False only when the operand is not a number.
func set_destination(object: Variant) -> bool:
    var id: Variant = _word(object)
    if id == null: return false
    if id >= 100 or destinations.has(id): return true
    var slot := destinations.find(EMPTY)
    if slot < 0: return true
    destinations[slot] = id
    emit_changed()
    return true

## Map_vResetDestination (00545d00 -> 004162c0): the first slot holding the id
## becomes empty.
func reset_destination(object: Variant) -> bool:
    var id: Variant = _word(object)
    if id == null: return false
    if id >= 100: return true
    var slot := destinations.find(id)
    if slot < 0: return true
    destinations[slot] = EMPTY
    emit_changed()
    return true

## Proc_ActivateEpoque (0053f780 -> 004162f0): epoques 0 to 3 only.
func activate_epoque(epoque: Variant, value: Variant) -> bool:
    var index: Variant = _word(epoque)
    var flag: Variant = _word(value)
    if index == null or flag == null: return false
    if index < 0 or index >= epoques.size(): return true
    epoques[index] = 1 if (flag & 0xff) != 0 else 0
    emit_changed()
    return true

func capture_snapshot() -> Dictionary:
    var flags := PackedInt32Array()
    for object in objects: flags.append(1 if object.enabled else 0)
    return {"version": 1, "objects": Array(flags), "destinations": Array(destinations), "epoques": Array(epoques)}

static func _integers(value: Variant, count: int, minimum: int, maximum: int) -> bool:
    if not value is Array or value.size() != count: return false
    for item in value:
        if not SNAPSHOT.integer(item, minimum, maximum): return false
    return true

func validate_snapshot(value: Variant) -> String:
    if not SNAPSHOT.keys(value, ["version", "objects", "destinations", "epoques"]) or not SNAPSHOT.integer(value["version"], 1, 1):
        return "Map state snapshot has unsupported fields."
    if not _integers(value["objects"], objects.size(), 0, 1) or not _integers(value["destinations"], destinations.size(), -2147483648, 99) \
            or not _integers(value["epoques"], epoques.size(), 0, 1):
        return "Map state snapshot values are malformed."
    return ""

func apply_snapshot(value: Variant) -> String:
    var error := validate_snapshot(value)
    if not error.is_empty(): return error
    for index in objects.size(): objects[index].enabled = int(value["objects"][index]) != 0
    for index in destinations.size(): destinations[index] = int(value["destinations"][index])
    for index in epoques.size(): epoques[index] = int(value["epoques"][index])
    emit_changed()
    return ""
