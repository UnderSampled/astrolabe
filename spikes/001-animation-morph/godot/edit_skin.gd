extends SceneTree
## Native editability of the merged skinned asset, in two processes:
##
##   --phase write   a USER scene inheriting the generated skinned scene, with
##                   a tinted material on one merged surface and one bone's
##                   rest moved, saved under overrides/ (the generator never
##                   writes there)
##   --phase check   in a fresh process: the user scene loads, references the
##                   generated meshes rather than copies, carries both edits,
##                   and plays a clip of the generated library
##
##   godot --headless --path <preview> --script res://spike/edit_skin.gd -- --rig <key> --phase write|check

const Lib := preload("res://spike/morph_lib.gd")
const USER_DIR := "res://overrides/animation-morph/skinned"
const TINT := Color(1.0, 0.55, 0.55)
const BONE := "channel_0"
const MOVE := Vector3(0.0, 0.05, 0.0)

func _initialize() -> void:
    var code: int = await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := args[args.find("--rig") + 1]
    var phase := args[args.find("--phase") + 1]
    var scene_path := ""
    for entry in Lib.read_json("res://report/skin.json").rigs:
        if entry.rig == key: scene_path = entry.scene
    var user_path := "%s/%s_user.tscn" % [USER_DIR, scene_path.get_file().get_basename()]
    if phase == "write":
        var base := load(scene_path) as PackedScene
        var root := base.instantiate(PackedScene.GEN_EDIT_STATE_MAIN_INHERITED) as Node3D
        var body := root.get_node("Body") as MeshInstance3D
        var material := (body.mesh as ArrayMesh).surface_get_material(0).duplicate() as Material
        if material is BaseMaterial3D: (material as BaseMaterial3D).albedo_color = TINT
        else: material.set_meta("user_tint", TINT)
        body.set_surface_override_material(0, material)
        var skeleton := root.get_node("Skeleton") as Skeleton3D
        var bone := skeleton.find_bone(BONE)
        var rest := skeleton.get_bone_rest(bone)
        skeleton.set_bone_rest(bone, Transform3D(rest.basis, rest.origin + MOVE))
        var packed := PackedScene.new()
        packed.pack(root)
        DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(USER_DIR))
        var error := ResourceSaver.save(packed, user_path)
        print("edit_skin write %s: %s" % [user_path, "saved" if error == OK else "error %d" % error])
        return 0 if error == OK else 1
    # check
    var generated := (load(scene_path) as PackedScene).instantiate() as Node3D
    var user := (load(user_path) as PackedScene).instantiate() as Node3D
    get_root().add_child(user)
    await process_frame
    var checks := {}
    var body := user.get_node("Body") as MeshInstance3D
    checks["mesh is the generated resource"] = body.mesh.resource_path == (generated.get_node("Body") as MeshInstance3D).mesh.resource_path
    var override := body.get_surface_override_material(0)
    checks["tinted surface override"] = override != null and ((override is BaseMaterial3D and (override as BaseMaterial3D).albedo_color == TINT) or override.get_meta("user_tint", Color()) == TINT)
    var skeleton := user.get_node("Skeleton") as Skeleton3D
    var base_rest := (generated.get_node("Skeleton") as Skeleton3D).get_bone_rest(skeleton.find_bone(BONE))
    checks["bone rest moved"] = skeleton.get_bone_rest(skeleton.find_bone(BONE)).origin.is_equal_approx(base_rest.origin + MOVE)
    checks["other bones unchanged"] = skeleton.get_bone_rest(skeleton.find_bone("channel_18")) == (generated.get_node("Skeleton") as Skeleton3D).get_bone_rest(skeleton.find_bone("channel_18"))
    var player := user.get_node("AnimationPlayer") as AnimationPlayer
    checks["generated libraries attached"] = player.has_animation(&"skinned_smooth/state_361") and player.has_animation(&"skinned/state_361")
    player.play(&"skinned_smooth/state_361")
    player.seek(5.2, true, true)
    checks["clip drives the skeleton"] = skeleton.get_bone_pose_position(skeleton.find_bone("channel_18")) != skeleton.get_bone_rest(skeleton.find_bone("channel_18")).origin
    generated.free()
    var failed := checks.values().count(false)
    print("edit_skin check %s: %d of %d pass %s" % [user_path, checks.size() - failed, checks.size(), JSON.stringify(checks)])
    return 0 if failed == 0 else 1
