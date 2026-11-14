extends CanvasLayer
## Authored session composition; generated presentation remains independently owned.
const VIEW = preload("res://addons/astrolabe/ui/inventory/screen.gd")
const PICKUP_FEEDBACK = preload("res://addons/astrolabe/ui/pickup_feedback.gd")
const DEFAULT_SCENE := "res://generated/hype/shared/inventory/en/inventory.tscn"
const DEFAULT_PICKUP_ARTWORK := "res://generated/hype/shared/inventory/en/pickup_artwork.tres"
signal unavailable(message: String)
@export var inventory_scene: PackedScene
@export var pickup_artwork: Resource
@export var inventory_key: Key = KEY_TAB
var view: VIEW
var owns_pause: bool = false

func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    layer = 20
    # Without converted control bindings the script's inventory action still
    # needs a key: the host's inventory_key stands for Inventory_Key.
    var preferences := get_node_or_null("/root/UserSettings")
    if preferences == null or preferences.call("get_control_bindings") == null:
        if not InputMap.has_action(&"TestInventoryMode"): InputMap.add_action(&"TestInventoryMode")
        if InputMap.action_get_events(&"TestInventoryMode").is_empty():
            var event := InputEventKey.new()
            event.physical_keycode = inventory_key
            InputMap.action_add_event(&"TestInventoryMode", event)

func source_display_pickup(item: int, milliseconds: int, from: float, to: float, x: int, y: int, width: int, height: int) -> bool:
    if pickup_artwork == null and ResourceLoader.exists(DEFAULT_PICKUP_ARTWORK):
        pickup_artwork = load(DEFAULT_PICKUP_ARTWORK) as Resource
    return PICKUP_FEEDBACK.display(self, pickup_artwork, item, milliseconds, from, to, x, y, width, height)

func open_inventory() -> bool:
    if is_instance_valid(view) and view.visible: return true
    var session := get_parent()
    if not session.has_method("inventory_available") or not bool(session.call("inventory_available")): return false
    if get_tree().paused: return false
    var actor := session.get("actor") as Node
    var state := actor.get("source_inventory") as Resource if actor != null else null
    if state == null: return false
    if not is_instance_valid(view):
        var scene := inventory_scene
        if scene == null and ResourceLoader.exists(DEFAULT_SCENE): scene = load(DEFAULT_SCENE) as PackedScene
        if scene == null:
            unavailable.emit("The inventory assets have not been generated. Required: " + DEFAULT_SCENE)
            return false
        view = scene.instantiate() as VIEW
        if view == null:
            unavailable.emit("The inventory scene is invalid.")
            return false
        view.hide()
        add_child(view)
        if not view.has_required_media():
            unavailable.emit("The inventory is missing required original artwork or font resources.")
            view.queue_free()
            view = null
            return false
        view.closed.connect(_leave_inventory)
        view.item_requested.connect(_item_requested)
    view.reset_motion()
    if not view.bind_state(state): return false
    # Modal pause is owned only while this view is open. No Brain, actor state,
    # quantities, fixture, or save is replaced to show the inventory.
    owns_pause = true
    get_tree().paused = true
    view.show()
    get_tree().call_group(&"source_hud_screen", "set_inventory_open", true)
    view.report("")
    view.focus_initial()
    return true

func close_inventory() -> void:
    if is_instance_valid(view):
        view.reset_motion()
        view.hide()
    get_tree().call_group(&"source_hud_screen", "set_inventory_open", false)
    if owns_pause and is_inside_tree(): get_tree().paused = false
    owns_pause = false

## Leaving by input. The press that leaves went down while the screen was up,
## so play resumes on the next frame, when that key is held and no longer a new
## press for the scripts: Hype's open rule tests the same key.
func _leave_inventory() -> void:
    if not is_instance_valid(view) or not view.visible: return
    view.reset_motion()
    view.hide()
    get_tree().call_group(&"source_hud_screen", "set_inventory_open", false)
    var process_frame := Engine.get_process_frames()
    var physics_frame := Engine.get_physics_frames()
    while is_inside_tree() and (Engine.get_process_frames() == process_frame or Engine.get_physics_frames() == physics_frame):
        await get_tree().process_frame
    if owns_pause and is_inside_tree(): get_tree().paused = false
    owns_pause = false

func _item_requested(item_id: int, kind: String) -> void:
    if not is_instance_valid(view) or view.inventory == null: return
    var quantities: Dictionary = view.inventory.call("presentation_quantities") if view.inventory.has_method("presentation_quantities") else view.inventory.get("quantities")
    var amount := int(quantities.get(item_id, 0))
    if not quantities.has(item_id) or amount == 0:
        view.report("This item is not available.")
        return
    if kind == "Weapon":
        if view.inventory.get("source_initialized"):
            if int(view.inventory.call("change_weapon", item_id)) != 1:
                var failure := str(view.inventory.get("last_failure"))
                view.report(failure if not failure.is_empty() else "This weapon is not admitted to the inventory.")
                return
        else:
            view.inventory.set("selected_weapon", item_id)
            view.inventory.emit_changed()
        view.report("")
        view.refresh()
    elif kind == "Object":
        # 0041d010: confirming the selected Object clears it (unequip); any
        # other Object replaces the selection (0041dd70). Weapons stay selected.
        if int(view.inventory.get("selected_object")) == item_id:
            view.inventory.call("unselect_object")
            view.report("")
            view.refresh()
            return
        if int(view.inventory.call("select_object", item_id)) != 1:
            var failure := str(view.inventory.get("last_failure"))
            view.report(failure if not failure.is_empty() else "This object is not admitted to the inventory.")
            return
        view.report("")
        view.refresh()
    elif kind in ["RestoreHP", "RestoreMP", "RestoreHPMP", "Poison"]:
        # 0041d010 confirms a consumable through 0041cd60, then takes one off.
        if not _use_consumable(item_id, kind):
            view.report("")
            return
        view.inventory.call("consume_one", item_id)
        view.report("")
        view.refresh()
    else:
        view.report("Using this item is not implemented yet.")

## 0041cd60: the item's availability value is the amount. Refused (false) when
## the stat it restores is already full, or life is already zero for Poison.
func _use_consumable(item_id: int, kind: String) -> bool:
    var actor := get_parent().get("actor") as Node
    if actor == null: return false
    var definition: Resource = view.inventory.call("_definition", item_id)
    if definition == null: return false
    var amount := int(definition.get("availability")) & 0xff
    var life: Resource = actor.get("source_hit_points")
    var magick: Resource = actor.get("source_magick")
    var life_full := life == null or int(life.current) == int(life.maximum)
    var mana_full := magick == null or int(magick.current_points) == int(magick.maximum_points)
    match kind:
        "RestoreHP":
            if life_full: return false
            life.current = mini(int(life.current) + amount, int(life.maximum))
        "RestoreMP":
            if mana_full: return false
            magick.current_points = mini(int(magick.current_points) + amount, int(magick.maximum_points))
        "RestoreHPMP":
            if life_full and mana_full: return false
            if life != null: life.current = mini(int(life.current) + amount, int(life.maximum))
            if magick != null: magick.current_points = mini(int(magick.current_points) + amount, int(magick.maximum_points))
        "Poison":
            if life == null or int(life.current) == 0: return false
            life.current = maxi(int(life.current) - amount, 0)
    return true

func _input(event: InputEvent) -> void:
    # The pause menu (and its Controls page) owns input while it pauses play.
    if get_tree().paused and not owns_pause: return
    if not _inventory_pressed(event): return
    # Tab is also Godot's focus-next key. Consume its non-echo press before GUI
    # focus navigation; release/echo events never toggle the modal a second time.
    get_viewport().set_input_as_handled()
    # Opening belongs to Hype's script: it tests its own guards on this key's
    # action (still pressed for it; consuming the event only stops GUI focus)
    # and then asks the session (source_request_inventory). The same key leaves.
    if is_instance_valid(view) and view.visible: _leave_inventory()

func _exit_tree() -> void:
    if owns_pause: get_tree().paused = false
    owns_pause = false

## The Controls page's inventory row (source Inventory_Key/Inventory_Pad);
## inventory_key applies when the converted bindings are absent.
func _inventory_pressed(event: InputEvent) -> bool:
    var preferences := get_node_or_null("/root/UserSettings")
    if preferences != null and preferences.call("get_control_bindings") != null:
        return bool(preferences.call("entry_event_pressed", event, ["Inventory_Key", "Inventory_Pad"]))
    var key := event as InputEventKey
    return key != null and key.pressed and not key.echo and key.physical_keycode == inventory_key
