extends SceneTree
## Developer start (ASTROLABE_START_LEVEL) -> real input -> the generated AI's
## inventory calls. Checks that Hype's own script opens the inventory screen
## (TestInventoryMode, then Proc_ActivateInventoryMotorMode), that the same key
## leaves it and it stays closed, and that the cheat actor's rules run
## Func_Inv_AddGold, Cond_Inv_FindObject and Func_Inv_RemoveObject and continue.
## usage: godot --path godot --headless --script res://tests/inventory_ai_probe.gd -- OUT.json
const CHEATS := "fix:/ai/models/535"
var report: Dictionary = {"outcome": "running", "checks": []}
var evidence_path := ""
var game: Node

func _initialize() -> void:
	call_deferred("run")

func finish(message: String) -> void:
	var failed: Array = report["checks"].filter(func(check): return not check["passed"])
	report["outcome"] = "failed" if failed or not message.is_empty() else "passed"
	report["message"] = message
	var file := FileAccess.open(evidence_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("INVENTORY_AI_PROBE ", JSON.stringify({"outcome": report["outcome"], "message": message, "failed": failed}))
	quit(0 if report["outcome"] == "passed" else 1)

func check(name: String, passed: bool, detail: Variant) -> void:
	report["checks"].append({"name": name, "passed": passed, "detail": detail})

func frames(count: int) -> void:
	for i in count: await physics_frame

func alive(brain: Node) -> bool:
	return is_instance_valid(brain) and bool(brain.get("running")) and str(brain.get("unsupported_failure")).is_empty()

## Sends the key the action is bound to through the ordinary input path.
func key_for(action: StringName, pressed: bool) -> bool:
	for bound in InputMap.action_get_events(action):
		var source := bound as InputEventKey
		if source == null: continue
		var event := InputEventKey.new()
		event.keycode = source.keycode if source.keycode != KEY_NONE else source.physical_keycode
		event.physical_keycode = source.physical_keycode if source.physical_keycode != KEY_NONE else source.keycode
		event.location = source.location
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		return true
	return false

func tap(action: StringName) -> void:
	Input.action_press(action)
	await frames(3)
	Input.action_release(action)
	await frames(20)

func occupied(inventory: Resource) -> int:
	var count := 0
	for slots in (inventory.get("categories") as Dictionary).values():
		for slot in slots:
			if int(slot) != -1: count += 1
	return count

func run() -> void:
	evidence_path = OS.get_cmdline_user_args()[0]
	root.size = Vector2i(1024, 768)
	var menu := (load("res://game/bootstrap.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	current_scene = menu
	var deadline := Time.get_ticks_msec() + 120000
	while (current_scene == null or current_scene == menu or not bool(current_scene.get("ready_to_play"))) and Time.get_ticks_msec() < deadline:
		await process_frame
	game = current_scene
	if game == null or game == menu or not bool(game.get("ready_to_play")):
		finish("the developer start did not reach play within 120 seconds")
		return
	report["level"] = str(game.get("level_path"))
	await frames(120)
	var actor: Node = game.get("actor")
	var brain: Node = game.get("brain")
	var host: Node = game.get("inventory_host")
	var inventory: Resource = actor.get("source_inventory")
	if inventory == null:
		finish("the main actor has no inventory")
		return
	# Cutscene and dialogue actors hold Hype's dsg_56 at 1 while they run, and his
	# open rule requires dsg_56 == 0 and dsg_53 == 1: wait out a level's opening.
	var waited_ms := Time.get_ticks_msec()
	var locked_press_opened := false
	if bool(brain.get("dsg_56")):
		# A press while the script's guard holds must not open the screen.
		key_for(&"TestInventoryMode", true)
		for i in 20: await process_frame
		key_for(&"TestInventoryMode", false)
		var locked_view: Variant = host.get("view")
		locked_press_opened = is_instance_valid(locked_view) and locked_view.visible
		check("guarded_press_does_not_open", not locked_press_opened and not paused, {"dsg_56": brain.get("dsg_56")})
	var guard_deadline := Time.get_ticks_msec() + 330000
	while (bool(brain.get("dsg_56")) or not bool(brain.get("dsg_53"))) and Time.get_ticks_msec() < guard_deadline:
		await process_frame
	await frames(60)
	report["guards_before_open"] = {"dsg_53": brain.get("dsg_53"), "dsg_56": brain.get("dsg_56"), "dsg_19": brain.get("dsg_19"), "dsg_84": brain.get("dsg_84"), "dsg_18": brain.get("dsg_18"), "waited_ms": Time.get_ticks_msec() - waited_ms}

	# Hype's script opens the screen from the bound key.
	if not key_for(&"TestInventoryMode", true):
		finish("TestInventoryMode has no key")
		return
	var opened := false
	for i in 90:
		await process_frame
		var view: Variant = host.get("view")
		if is_instance_valid(view) and view.visible:
			opened = true
			break
	key_for(&"TestInventoryMode", false)
	check("script_opens_inventory", opened and paused, {"opened": opened, "paused": paused, "dsg_18": brain.get("dsg_18")})
	check("open_rule_set_its_flag", bool(brain.get("dsg_18")), brain.get("dsg_18"))
	for i in 10: await process_frame
	# The same key leaves, and the script does not reopen it from that press.
	key_for(&"TestInventoryMode", true)
	var closed_on_press: bool = not host.get("view").visible
	for i in 5: await process_frame
	key_for(&"TestInventoryMode", false)
	await frames(60)
	var view_after: Variant = host.get("view")
	check("key_leaves_and_stays_closed", closed_on_press and not (is_instance_valid(view_after) and view_after.visible) and not paused, {"closed_on_press": closed_on_press, "paused": paused})
	# A new press opens it again.
	key_for(&"TestInventoryMode", true)
	var reopened := false
	for i in 90:
		await process_frame
		if host.get("view").visible:
			reopened = true
			break
	key_for(&"TestInventoryMode", false)
	for i in 10: await process_frame
	key_for(&"TestInventoryMode", true)
	for i in 5: await process_frame
	key_for(&"TestInventoryMode", false)
	await frames(60)
	check("new_press_reopens_then_leaves", reopened and not host.get("view").visible and not paused, {"reopened": reopened, "paused": paused})
	check("hype_brain_running_after_inventory", alive(brain), str(brain.get("unsupported_failure")))

	var cheat: Node = null
	for candidate in (game.get("level") as Node).find_children("Brain", "Node", true, false):
		if str(candidate.get("source_model_path")) == CHEATS: cheat = candidate
	if cheat == null:
		report["cheats"] = "no actor with %s in this level" % CHEATS
		finish("")
		return
	# Func_Inv_AddGold(random 0..100): some press in twenty adds gold.
	var gold_before := int(inventory.get("gold"))
	var gold_presses := 0
	while gold_presses < 20 and int(inventory.get("gold")) == gold_before:
		await tap(&"Button_Cheat_Plastycks")
		gold_presses += 1
	check("add_gold_rule_adds_gold", int(inventory.get("gold")) > gold_before and alive(cheat), {"before": gold_before, "after": inventory.get("gold"), "presses": gold_presses, "failure": str(cheat.get("unsupported_failure"))})
	# Galarneau ad: add when Cond_Inv_FindObject is false, else Func_Inv_RemoveObject.
	var slots_before := occupied(inventory)
	await tap(&"Button_CheatInv_Galarneau_Ad")
	var slots_added := occupied(inventory)
	var added_result := int(cheat.get("dsg_1"))
	await tap(&"Button_CheatInv_Galarneau_Ad")
	var slots_removed := occupied(inventory)
	var removed_result := int(cheat.get("dsg_1"))
	await tap(&"Button_CheatInv_Galarneau_Ad")
	check("find_object_selects_add_then_remove", slots_added == slots_before + 1 and slots_removed == slots_before and removed_result == 1 and occupied(inventory) == slots_before + 1 and alive(cheat),
		{"before": slots_before, "after_first": slots_added, "first_result": added_result, "after_second": slots_removed, "second_result": removed_result, "after_third": occupied(inventory), "failure": str(cheat.get("unsupported_failure")), "inventory_failure": str(inventory.get("last_failure"))})
	check("hype_brain_running_at_end", alive(brain), str(brain.get("unsupported_failure")))
	finish("")
