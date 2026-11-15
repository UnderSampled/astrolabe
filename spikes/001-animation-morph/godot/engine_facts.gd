extends SceneTree
## Measured Godot facts the pipeline depends on, on the pinned binary. The 4.7
## class reference states the API contract; this records what the 4.7.2 build
## actually does, so the converter does not rest on an assumed enum or default.
##
##   godot [--headless] --path <preview> --script res://spike/engine_facts.gd -- --out res://report/engine-facts.json
## Without --headless (under Xvfb) the GPU blend-shape evaluation is rendered too.

var facts := {}

func _initialize() -> void:
    run()

func run() -> void:
    var out := "res://report/engine-facts.json"
    var args := OS.get_cmdline_user_args()
    if "--out" in args: out = args[args.find("--out") + 1]
    facts["godot"] = Engine.get_version_info().string
    facts["display"] = DisplayServer.get_name()
    blend_shape_storage()
    blend_shape_track()
    key_transition_step()
    transform_interpolation()
    inherited_scene()
    uid_determinism()
    if DisplayServer.get_name() != "headless":
        await gpu_blend_shapes()
    var file := FileAccess.open(out, FileAccess.WRITE)
    file.store_string(JSON.stringify(facts, " "))
    file.close()
    print(JSON.stringify(facts, " "))
    quit(0)

func triangle_arrays(points: PackedVector3Array, normals: PackedVector3Array, with_uv := true) -> Array:
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = points
    arrays[Mesh.ARRAY_NORMAL] = normals
    if with_uv:
        var uvs := PackedVector2Array()
        for i in points.size(): uvs.append(Vector2(float(i % 3) * 0.5, float(i / 3) * 0.25))
        arrays[Mesh.ARRAY_TEX_UV] = uvs
    return arrays

func sample_points(seed_value: int, count: int) -> PackedVector3Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_value
    var points := PackedVector3Array()
    for i in count:
        points.append(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-0.2, 0.2)))
    return points

func flat_normals(points: PackedVector3Array) -> PackedVector3Array:
    var normals := PackedVector3Array()
    for i in range(0, points.size(), 3):
        var n := (points[i + 1] - points[i]).cross(points[i + 2] - points[i]).normalized()
        if n == Vector3.ZERO: n = Vector3.BACK
        for j in 3: normals.append(n)
    return normals

func morph_mesh(base: PackedVector3Array, shape: PackedVector3Array, mode: Mesh.BlendShapeMode) -> ArrayMesh:
    var mesh := ArrayMesh.new()
    mesh.blend_shape_mode = mode
    mesh.add_blend_shape(&"shape")
    var shape_arrays := triangle_arrays(shape, flat_normals(shape), false)
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(base, flat_normals(base)), [shape_arrays])
    return mesh

## What the API stores and returns for a blend shape, and which channels it accepts.
func blend_shape_storage() -> void:
    var base := sample_points(1, 12)
    var shape := sample_points(2, 12)
    var fresh := ArrayMesh.new()
    facts["default_blend_shape_mode"] = fresh.blend_shape_mode
    facts["BLEND_SHAPE_MODE_NORMALIZED"] = Mesh.BLEND_SHAPE_MODE_NORMALIZED
    facts["BLEND_SHAPE_MODE_RELATIVE"] = Mesh.BLEND_SHAPE_MODE_RELATIVE
    var mesh := morph_mesh(base, shape, Mesh.BLEND_SHAPE_MODE_RELATIVE)
    var stored: Array = mesh.surface_get_blend_shape_arrays(0)
    var back: PackedVector3Array = stored[0][Mesh.ARRAY_VERTEX]
    var worst := 0.0
    for i in shape.size(): worst = maxf(worst, back[i].distance_to(shape[i]))
    facts["blend_shape_arrays_roundtrip_absolute_max_error"] = worst
    facts["blend_shape_arrays_position_bit_exact"] = back == shape
    var back_base: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
    facts["base_arrays_position_bit_exact"] = back_base == base
    var normal_back: PackedVector3Array = stored[0][Mesh.ARRAY_NORMAL]
    var normal_base_back: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
    var normal_in := flat_normals(shape)
    var angle := 0.0
    for i in normal_in.size(): angle = maxf(angle, rad_to_deg(normal_back[i].angle_to(normal_in[i])))
    facts["blend_shape_normal_roundtrip_max_degrees"] = angle
    # The same normal stored in a plain surface and in a blend shape: equal after storage?
    var plain := ArrayMesh.new()
    plain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(shape, normal_in))
    var plain_normals: PackedVector3Array = plain.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
    facts["normal_storage_equal_between_plain_surface_and_blend_shape"] = plain_normals == normal_back
    facts["stored_blend_shape_array_slots"] = []
    for slot in Mesh.ARRAY_MAX:
        if stored[0][slot] != null: facts["stored_blend_shape_array_slots"].append(slot)
    facts["surface_format_has_blend_flag"] = mesh.surface_get_format(0)
    # A shape that also supplies UV: accepted, ignored or an error?
    var with_uv := ArrayMesh.new()
    with_uv.add_blend_shape(&"shape")
    with_uv.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(base, flat_normals(base)), [triangle_arrays(shape, flat_normals(shape), true)])
    facts["shape_with_uv_surface_count"] = with_uv.get_surface_count()
    if with_uv.get_surface_count() == 1:
        facts["shape_with_uv_returned_slots"] = []
        for slot in Mesh.ARRAY_MAX:
            if with_uv.surface_get_blend_shape_arrays(0)[0][slot] != null: facts["shape_with_uv_returned_slots"].append(slot)
    # Registering a shape name after a surface exists.
    var late := ArrayMesh.new()
    late.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(base, flat_normals(base)))
    late.add_blend_shape(&"late")
    facts["add_blend_shape_after_surface_count"] = late.get_blend_shape_count()
    # Text save and reload keeps names and data.
    var path := "res://report/_facts_morph.tres"
    ResourceSaver.save(mesh, path)
    var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
    facts["tres_reload_blend_shape_name"] = str(loaded.get_blend_shape_name(0))
    facts["tres_reload_shape_positions_bit_exact"] = loaded.surface_get_blend_shape_arrays(0)[0][Mesh.ARRAY_VERTEX] == shape
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## Blend-shape track sampling: which key a time between two keys returns.
func blend_shape_track() -> void:
    var animation := Animation.new()
    animation.length = 1.0
    var track := animation.add_track(Animation.TYPE_BLEND_SHAPE)
    animation.track_set_path(track, NodePath("Mesh:shape"))
    animation.blend_shape_track_insert_key(track, 0.0, 0.0)
    animation.blend_shape_track_insert_key(track, 0.5, 1.0)
    var result := {}
    for mode in [Animation.INTERPOLATION_NEAREST, Animation.INTERPOLATION_LINEAR]:
        animation.track_set_interpolation_type(track, mode)
        var samples := {}
        for time in [0.0, 0.25, 0.4999, 0.5, 0.75]:
            samples[str(time)] = animation.blend_shape_track_interpolate(track, time)
        result["interpolation_%d" % mode] = samples
    facts["blend_shape_track_samples"] = result
    # Through a real AnimationPlayer and MeshInstance3D, advanced manually.
    var root := Node3D.new()
    var instance := MeshInstance3D.new()
    instance.name = "Mesh"
    instance.mesh = morph_mesh(sample_points(1, 12), sample_points(2, 12), Mesh.BLEND_SHAPE_MODE_RELATIVE)
    root.add_child(instance)
    var player := AnimationPlayer.new()
    player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
    root.add_child(player)
    var library := AnimationLibrary.new()
    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
    library.add_animation(&"clip", animation)
    player.add_animation_library(&"", library)
    get_root().add_child(root)
    player.play(&"clip")
    var mixer := {}
    for time in [0.0, 0.25, 0.4999, 0.5, 0.75]:
        player.seek(time, true, true)
        mixer[str(time)] = instance.get_blend_shape_value(0)
    facts["animation_player_nearest_blend_shape_values"] = mixer
    root.queue_free()

## A key's transition of 0 inside a linearly interpolated track: does the value
## hold until the next key (a native per-interval step, no extra hold key)?
func key_transition_step() -> void:
    var animation := Animation.new()
    animation.length = 1.5
    var blend := animation.add_track(Animation.TYPE_BLEND_SHAPE)
    animation.track_set_path(blend, NodePath("Mesh:shape"))
    animation.track_set_interpolation_type(blend, Animation.INTERPOLATION_LINEAR)
    var value := animation.add_track(Animation.TYPE_VALUE)
    animation.track_set_path(value, NodePath(".:position"))
    animation.track_set_interpolation_type(value, Animation.INTERPOLATION_LINEAR)
    for key in 3:
        animation.blend_shape_track_insert_key(blend, 0.5 * key, float(key))
        animation.track_insert_key(value, 0.5 * key, Vector3(key, 0, 0))
    # First interval held, second interval tweened.
    animation.track_set_key_transition(blend, 0, 0.0)
    animation.track_set_key_transition(value, 0, 0.0)
    var samples := {}
    for time in [0.0, 0.25, 0.4999, 0.5, 0.75, 1.0]:
        samples[str(time)] = [animation.blend_shape_track_interpolate(blend, time), (animation.value_track_interpolate(value, time) as Vector3).x]
    facts["linear_track_key_transition_zero_then_one"] = samples
    # Does a key inserted very close to an existing key replace it?
    var close := Animation.new()
    close.length = 20.0
    var track := close.add_track(Animation.TYPE_VALUE)
    close.track_set_path(track, NodePath(".:position"))
    close.track_insert_key(track, 10.0, Vector3.ZERO)
    close.track_insert_key(track, 10.0 - 0.0001, Vector3.ONE)
    var early := Animation.new()
    early.length = 20.0
    var early_track := early.add_track(Animation.TYPE_VALUE)
    early.track_set_path(early_track, NodePath(".:position"))
    early.track_insert_key(early_track, 1.0, Vector3.ZERO)
    early.track_insert_key(early_track, 1.0 - 0.0001, Vector3.ONE)
    facts["keys_after_inserting_0_0001s_before_a_key"] = {"at_10s": close.track_get_key_count(track), "at_1s": early.track_get_key_count(early_track)}

## A value track of Transform3D at and between keys, for a sheared basis.
func transform_interpolation() -> void:
    var a := Transform3D(Basis(Vector3(1, 0.2, 0), Vector3(0.3, 0.9, 0.1), Vector3(0, 0.1, 1.2)), Vector3(1, 2, 3))
    var b := Transform3D(Basis(Vector3(0.9, 0.3, 0.1), Vector3(0.2, 1.0, 0.0), Vector3(0.1, 0.0, 1.1)), Vector3(2, 2, 2))
    var animation := Animation.new()
    animation.length = 1.0
    var track := animation.add_track(Animation.TYPE_VALUE)
    animation.track_set_path(track, NodePath(".:transform"))
    animation.track_insert_key(track, 0.0, a)
    animation.track_insert_key(track, 0.5, b)
    animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
    var at_key: Transform3D = animation.value_track_interpolate(track, 0.0)
    var middle: Transform3D = animation.value_track_interpolate(track, 0.25)
    var lerped := Transform3D(Basis(a.basis.x.lerp(b.basis.x, 0.5), a.basis.y.lerp(b.basis.y, 0.5), a.basis.z.lerp(b.basis.z, 0.5)), a.origin.lerp(b.origin, 0.5))
    facts["transform_value_track_linear"] = {
        "at_key_equals_key": at_key == a,
        "at_key_max_component_error": matrix_error(at_key, a),
        "middle_vs_componentwise_lerp_max_error": matrix_error(middle, lerped),
    }
    # Component-wise Vector3 sub-property tracks keep a sheared key exactly.
    var parts := Animation.new()
    parts.length = 1.0
    var x := parts.add_track(Animation.TYPE_VALUE)
    parts.track_set_path(x, NodePath(".:transform:basis:x"))
    parts.track_insert_key(x, 0.0, a.basis.x)
    parts.track_insert_key(x, 0.5, b.basis.x)
    parts.track_set_interpolation_type(x, Animation.INTERPOLATION_LINEAR)
    facts["vector_subproperty_track_at_key_exact"] = parts.value_track_interpolate(x, 0.0) == a.basis.x

func matrix_error(p: Transform3D, q: Transform3D) -> float:
    var worst := 0.0
    for column in 3:
        worst = maxf(worst, (p.basis[column] - q.basis[column]).abs().max_axis_index() * 0.0 + (p.basis[column] - q.basis[column]).length())
    return maxf(worst, (p.origin - q.origin).length())

## Packing an instantiated scene with added nodes as an inherited scene.
func inherited_scene() -> void:
    var base_root := Node3D.new()
    base_root.name = "Base"
    var child := Node3D.new()
    child.name = "Child"
    base_root.add_child(child)
    child.owner = base_root
    var base := PackedScene.new()
    base.pack(base_root)
    ResourceSaver.save(base, "res://report/_facts_base.tscn")
    base_root.free()
    var loaded := load("res://report/_facts_base.tscn") as PackedScene
    var instance := loaded.instantiate(PackedScene.GEN_EDIT_STATE_MAIN_INHERITED)
    var added := MeshInstance3D.new()
    added.name = "Added"
    instance.get_node("Child").add_child(added)
    added.owner = instance
    instance.get_node("Child").position = Vector3(1, 2, 3)
    var derived := PackedScene.new()
    var packed := derived.pack(instance)
    ResourceSaver.save(derived, "res://report/_facts_derived.tscn")
    instance.free()
    var text := FileAccess.get_file_as_string("res://report/_facts_derived.tscn")
    facts["inherited_scene"] = {
        "pack_error": packed,
        "root_is_instance_of_base": text.contains("instance=ExtResource("),
        "stores_only_differences": not text.contains("[node name=\"Child\" type="),
        "added_node_parent": text.contains("[node name=\"Added\" type=\"MeshInstance3D\" parent=\"Child\""),
    }
    for path in ["res://report/_facts_base.tscn", "res://report/_facts_derived.tscn"]:
        DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

## Does saving the same path twice (after deleting it) keep the UID?
func uid_determinism() -> void:
    var path := "res://report/_facts_uid.tres"
    var first := save_and_read_uid(path)
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    var second := save_and_read_uid(path)
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    facts["uid"] = {
        "first": first, "second_after_delete": second, "stable_without_help": first == second,
        "create_id_for_path_available": ResourceUID.has_method("create_id_for_path"),
        "create_id_for_path": ResourceUID.id_to_text(ResourceUID.create_id_for_path(path)) if ResourceUID.has_method("create_id_for_path") else "",
    }

func save_and_read_uid(path: String) -> String:
    var resource := Resource.new()
    ResourceSaver.save(resource, path)
    var text := FileAccess.get_file_as_string(path)
    var start := text.find("uid=\"")
    return text.substr(start + 5, text.find("\"", start + 5) - start - 5) if start >= 0 else ""

## GPU evaluation: weight 1 against the plain frame mesh, both blend modes.
func gpu_blend_shapes() -> void:
    var base := sample_points(3, 60)
    var shape := sample_points(4, 60)
    var result := {}
    var reference := ArrayMesh.new()
    reference.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(shape, flat_normals(shape)))
    var reference_image := await render(reference, [])
    for mode in [Mesh.BLEND_SHAPE_MODE_RELATIVE, Mesh.BLEND_SHAPE_MODE_NORMALIZED]:
        var mesh := morph_mesh(base, shape, mode)
        var image := await render(mesh, [1.0])
        result["mode_%d_weight_1_vs_frame_mesh" % mode] = image_difference(image, reference_image)
        var rest := await render(mesh, [0.0])
        var base_mesh := ArrayMesh.new()
        base_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(base, flat_normals(base)))
        result["mode_%d_weight_0_vs_base_mesh" % mode] = image_difference(rest, await render(base_mesh, []))
        var half := PackedVector3Array()
        for i in base.size(): half.append(base[i].lerp(shape[i], 0.5))
        var half_mesh := ArrayMesh.new()
        half_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, triangle_arrays(half, flat_normals(half)))
        result["mode_%d_weight_half_vs_cpu_lerp" % mode] = image_difference(await render(mesh, [0.5]), await render(half_mesh, []))
    result["reference_nonblack_pixels"] = image_difference(reference_image, Image.create(256, 256, false, reference_image.get_format())).differing_pixels
    facts["gpu_blend_shapes"] = result

func render(mesh: Mesh, weights: Array) -> Image:
    var viewport := SubViewport.new()
    viewport.size = Vector2i(256, 256)
    viewport.own_world_3d = true
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    viewport.transparent_bg = false
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 2.4
    camera.position = Vector3(0, 0, 3)
    viewport.add_child(camera)
    var instance := MeshInstance3D.new()
    instance.mesh = mesh
    var material := StandardMaterial3D.new()
    material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    material.cull_mode = BaseMaterial3D.CULL_DISABLED
    material.albedo_color = Color(1, 1, 1)
    material.vertex_color_use_as_albedo = false
    instance.material_override = material
    viewport.add_child(instance)
    for i in weights.size(): instance.set_blend_shape_value(i, weights[i])
    get_root().add_child(viewport)
    for i in 3: await process_frame
    await RenderingServer.frame_post_draw
    var image := viewport.get_texture().get_image()
    viewport.queue_free()
    await process_frame
    return image

func image_difference(a: Image, b: Image) -> Dictionary:
    var differing := 0
    var worst := 0.0
    for y in a.get_height():
        for x in a.get_width():
            var p := a.get_pixel(x, y)
            var q := b.get_pixel(x, y)
            var d := maxf(maxf(absf(p.r - q.r), absf(p.g - q.g)), absf(p.b - q.b))
            if d > 0.0:
                differing += 1
                worst = maxf(worst, d)
    return {"differing_pixels": differing, "max_channel_difference": worst}
