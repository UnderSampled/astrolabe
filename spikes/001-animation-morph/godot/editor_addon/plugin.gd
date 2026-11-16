@tool
extends EditorPlugin
## Animation-morph spike: one scripted USER edit, made through the editor's own
## operations, so the saved files are what a person using the editor would get:
##
##   1. Scene > New Inherited Scene of a GENERATED alternate actor scene.
##   2. A user material on a morph group node (surface override).
##   3. A user AnimationLibrary "user" holding an edited copy of one generated
##      clip (the keys of one blend-shape track exaggerated), added to the
##      AnimationPlayer. The job names the source library ("smooth" or "morph").
##   4. Save Scene As into the user-owned res://overrides/ folder.
##
## The job comes from res://report/edit-job.json; the result is written to
## res://report/edit-result.json. Nothing under generated/ or modern/ is saved.

const JOB := "res://report/edit-job.json"
const RESULT := "res://report/edit-result.json"

var _started := false
var _frames := 0

func _enter_tree() -> void:
    set_process(true)

func _process(_delta: float) -> void:
    if _started or not FileAccess.file_exists(JOB): return
    var filesystem := EditorInterface.get_resource_filesystem()
    if filesystem.is_scanning(): return
    _frames += 1
    if _frames < 10: return  # let the first scan results settle
    _started = true
    var result := run(JSON.parse_string(FileAccess.get_file_as_string(JOB)))
    var file := FileAccess.open(RESULT, FileAccess.WRITE)
    file.store_string(JSON.stringify(result, " "))
    file.close()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(JOB))
    get_tree().quit(0 if result.get("ok", false) else 1)

func run(job: Dictionary) -> Dictionary:
    var result := {"ok": false, "editor": Engine.get_version_info().string, "is_editor": Engine.is_editor_hint(), "steps": []}
    var folder: String = job.folder
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
    # 1. New inherited scene of the generated alternate.
    EditorInterface.open_scene_from_path(job.base_scene, true)
    var root := EditorInterface.get_edited_scene_root()
    if root == null:
        result["error"] = "editor did not open an inherited scene"
        return result
    result.steps.append("new inherited scene of %s, root %s" % [job.base_scene, root.name])
    # 2. User material on the group node.
    var node := root.get_node_or_null(job.group_node) as MeshInstance3D
    if node == null:
        result["error"] = "group node %s not found" % job.group_node
        return result
    var base_material := node.mesh.surface_get_material(0) as StandardMaterial3D
    var material := base_material.duplicate() as StandardMaterial3D
    material.albedo_color = Color(job.tint[0], job.tint[1], job.tint[2])
    material.resource_name = "user tint"
    var material_path := folder + "/user_tint.material.tres"
    ResourceSaver.save(material, material_path)
    material = load(material_path)
    node.set_surface_override_material(0, material)
    result.steps.append("surface override material %s on %s" % [material_path, job.group_node])
    # 3. User library with an edited copy of one generated clip.
    var player := root.get_node("AnimationPlayer") as AnimationPlayer
    var source_library := str(job.get("library", "smooth"))
    var source := player.get_animation(StringName("%s/%s" % [source_library, str(job.clip)]))
    if source == null:
        result["error"] = "generated clip %s/%s not found" % [source_library, job.clip]
        return result
    var clip := source.duplicate(false) as Animation
    var edited := 0
    var edited_track := ""
    for track in clip.get_track_count():
        if clip.track_get_type(track) != Animation.TYPE_BLEND_SHAPE: continue
        var path := str(clip.track_get_path(track))
        # "auto": the first blend-shape track of the group node that has a positive key.
        if str(job.blend_track) == "auto":
            if not edited_track.is_empty() or not path.begins_with(str(job.group_node) + ":"): continue
        elif path != str(job.blend_track): continue
        for key in clip.track_get_key_count(track):
            if float(clip.track_get_key_value(track, key)) > 0.0:
                clip.track_set_key_value(track, key, float(job.exaggerate))
                edited += 1
        if edited > 0: edited_track = path
    clip.set_meta("user_edit", "keys of %s set to %s" % [edited_track, str(job.exaggerate)])
    var library := AnimationLibrary.new()
    library.add_animation(StringName(job.clip), clip)
    var library_path := folder + "/user.animations.tres"
    ResourceSaver.save(library, library_path)
    library = load(library_path)
    player.add_animation_library(&"user", library)
    result.steps.append("user library %s from %s/%s with %d edited keys on %s" % [library_path, source_library, job.clip, edited, edited_track])
    # 4. Save Scene As, user-owned.
    EditorInterface.mark_scene_as_unsaved()
    EditorInterface.save_scene_as(job.save_as)
    result.steps.append("saved scene as %s" % job.save_as)
    result["edited_keys"] = edited
    result["edited_track"] = edited_track
    result["files"] = [job.save_as, material_path, library_path]
    result["ok"] = FileAccess.file_exists(job.save_as) and edited > 0
    return result
