extends SceneTree
## Editability of the generated native resources: edit through ordinary Godot
## APIs, save, and reload in a FRESH process.
##
##   --write   loads a generated morph ArrayMesh and a generated tweened clip,
##             edits user-owned duplicates (move one blend-shape vertex, rename
##             the shape; change one key and add one) and saves them as text
##             resources under res://report/edit-reload/ (this test's own
##             folder: it rewrites them on every run, so they are kept out of
##             the user-owned res://overrides/ tree).
##   --read    (another process) loads the saved files and compares them with
##             the expectation the first process wrote; also checks that the
##             generator-owned source files still match the manifest.
##
## The generator-owned files are never saved to; a deeper edit is made on an
## independently owned duplicate, which then no longer follows regeneration.

const Lib := preload("res://spike/morph_lib.gd")
const FOLDER := "res://report/edit-reload"
const MESH := Lib.OUT_ROOT + "/levels/brigand/characters/py__9be4a22f/06ed3fde26b1/meshes/exact_1.mesh.tres"
const LIBRARY := Lib.OUT_ROOT + "/levels/brigand/characters/py__9be4a22f/06ed3fde26b1/smooth.animations.res"
const EXPECT := "res://report/edit-reload-expected.json"

func _init() -> void:
    var args := OS.get_cmdline_user_args()
    quit(write() if "--write" in args else read())

func write() -> int:
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FOLDER))
    var source := load(MESH) as ArrayMesh
    # Mesh: rebuild the surface through the public arrays API with one edited shape vertex.
    var arrays := source.surface_get_arrays(0)
    var shapes := source.surface_get_blend_shape_arrays(0)
    var positions: PackedVector3Array = shapes[0][Mesh.ARRAY_VERTEX]
    var moved := positions[0] + Vector3(0.0, 0.05, 0.0)
    positions[0] = moved
    shapes[0][Mesh.ARRAY_VERTEX] = positions
    var blend := []
    for shape in shapes:
        var only := []
        only.resize(Mesh.ARRAY_MAX)
        only[Mesh.ARRAY_VERTEX] = shape[Mesh.ARRAY_VERTEX]
        only[Mesh.ARRAY_NORMAL] = shape[Mesh.ARRAY_NORMAL]
        if arrays[Mesh.ARRAY_TANGENT] != null: only[Mesh.ARRAY_TANGENT] = shape[Mesh.ARRAY_TANGENT]
        blend.append(only)
    var edited := ArrayMesh.new()
    edited.blend_shape_mode = source.blend_shape_mode
    for shape in source.get_blend_shape_count():
        edited.add_blend_shape(source.get_blend_shape_name(shape))
    edited.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, blend, {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
    edited.surface_set_name(0, source.surface_get_name(0))
    edited.surface_set_material(0, source.surface_get_material(0))
    edited.set_blend_shape_name(0, &"user_renamed_shape")
    edited.custom_aabb = source.custom_aabb
    var mesh_path := FOLDER + "/exact_1_user.mesh.tres"
    var saved_mesh := ResourceSaver.save(edited, mesh_path)
    # Animation: one key changed, one key added, on a duplicate of a generated clip.
    var library := load(LIBRARY) as AnimationLibrary
    var clip_name := library.get_animation_list()[0]
    var clip := library.get_animation(clip_name).duplicate(false) as Animation
    var track := -1
    for candidate in clip.get_track_count():
        if clip.track_get_type(candidate) == Animation.TYPE_BLEND_SHAPE and clip.track_get_key_count(candidate) > 1: track = candidate
    var path := str(clip.track_get_path(track))
    clip.track_set_key_value(track, 1, 0.625)
    var added_time := clip.track_get_key_time(track, 1) + 0.0123
    clip.blend_shape_track_insert_key(track, added_time, 0.375)
    var keys := clip.track_get_key_count(track)
    clip.resource_name = "user_edit_of_%s" % clip_name
    var clip_path := FOLDER + "/clip_user.tres"
    var saved_clip := ResourceSaver.save(clip, clip_path)
    Lib.write_json(EXPECT, {
        "mesh": mesh_path, "clip": clip_path, "moved_vertex": var_to_str(moved), "untouched_vertex": var_to_str(positions[1]),
        "shape_name": "user_renamed_shape", "shape_count": source.get_blend_shape_count(),
        "track": path, "keys": keys, "changed_key_value": 0.625, "added_key_time": Lib.f32(added_time), "added_key_value": 0.375,
        "save_errors": [saved_mesh, saved_clip],
        "generator_sources": {MESH: Lib.sha256(MESH), LIBRARY: Lib.sha256(LIBRARY)},
    })
    print("edit_reload write: mesh %d clip %d" % [saved_mesh, saved_clip])
    return 0 if saved_mesh == OK and saved_clip == OK else 1

func read() -> int:
    var expected: Dictionary = Lib.read_json(EXPECT)
    var manifest: Dictionary = Lib.read_json(Lib.OUT_ROOT + "/manifest.json")
    var mesh := load(expected.mesh) as ArrayMesh
    var clip := load(expected.clip) as Animation
    var checks := {}
    var positions: PackedVector3Array = mesh.surface_get_blend_shape_arrays(0)[0][Mesh.ARRAY_VERTEX]
    checks["moved_vertex_persisted"] = var_to_str(positions[0]) == expected.moved_vertex
    checks["other_vertex_unchanged"] = var_to_str(positions[1]) == expected.untouched_vertex
    checks["shape_renamed"] = str(mesh.get_blend_shape_name(0)) == expected.shape_name
    checks["shape_count_kept"] = mesh.get_blend_shape_count() == int(expected.shape_count)
    checks["material_reference_kept"] = mesh.surface_get_material(0) != null and mesh.surface_get_material(0).resource_path.begins_with("res://generated/")
    var track := clip.find_track(NodePath(expected.track), Animation.TYPE_BLEND_SHAPE)
    checks["track_found"] = track >= 0
    if track >= 0:
        checks["key_count"] = clip.track_get_key_count(track) == int(expected.keys)
        var found_changed := false
        var found_added := false
        for key in clip.track_get_key_count(track):
            if is_equal_approx(float(clip.track_get_key_value(track, key)), expected.changed_key_value): found_changed = true
            if is_equal_approx(clip.track_get_key_time(track, key), expected.added_key_time) and is_equal_approx(float(clip.track_get_key_value(track, key)), expected.added_key_value): found_added = true
        checks["changed_key_persisted"] = found_changed
        checks["added_key_persisted"] = found_added
    for source in expected.generator_sources:
        var asset: Variant = manifest.assets.get(source.trim_prefix(Lib.OUT_ROOT + "/"))
        checks["generator_file_untouched %s" % source.get_file()] = Lib.sha256(source) == expected.generator_sources[source] and asset != null and asset.sha256 == Lib.sha256(source)
    var failed := []
    for name in checks:
        if not checks[name]: failed.append(name)
    Lib.write_json("res://report/edit-reload.json", {"checks": checks, "failed": failed, "files": [expected.mesh, expected.clip]})
    print("edit_reload read: %d checks, failed %s" % [checks.size(), str(failed)])
    return 1 if not failed.is_empty() else 0
