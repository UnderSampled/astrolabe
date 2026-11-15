extends SceneTree
## User-owned overrides and regeneration.
##
## Ownership:
##   res://generated/...                generator-owned classic base (the converter)
##   res://modern/animation-morph/...   generator-owned alternates (convert.gd) + manifest.json
##   res://overrides/animation-morph/   USER-owned: inherited scenes, materials, AnimationLibraries
##
## The generator never writes under overrides/. This tool only READS user files,
## except for the lock that `--adopt` writes beside them at the user's request:
##
##   --adopt   record, per user file, its bytes and exactly what it uses from
##             generator-owned assets (base scene, nodes, blend-shape names,
##             surfaces, animation track targets) with the manifest signature
##             of each asset at that moment.
##   --check   after a regeneration: are the user bytes unchanged, is every
##             recorded use still there, did a signature change? Writes
##             res://modern/animation-morph/override-status.json (generator
##             side) and res://report/override-check.json. An override whose
##             uses no longer resolve is INCOMPATIBLE: it is reported and the
##             preview refuses it; its files are left alone.
##
## No merging of user edits into generator-owned files is attempted or promised.

const Lib := preload("res://spike/morph_lib.gd")
const USER_ROOT := "res://overrides/animation-morph"
const LOCK := USER_ROOT + "/override.lock.json"

func _init() -> void:
    quit(run())

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var manifest: Variant = Lib.read_json(Lib.OUT_ROOT + "/manifest.json")
    if not (manifest is Dictionary):
        push_error("overrides: no generator manifest")
        return 2
    if "--adopt" in args: return adopt(manifest)
    if "--check" in args:
        var tag := ""
        if "--tag" in args: tag = args[args.find("--tag") + 1]
        return check(manifest, tag)
    push_error("overrides: --adopt or --check")
    return 2

func user_files(directory: String = USER_ROOT) -> Array[String]:
    var out: Array[String] = []
    for name in DirAccess.get_files_at(directory):
        if name.ends_with(".tscn") or name.ends_with(".tres") or name.ends_with(".res"):
            out.append(directory + "/" + name)
    for name in DirAccess.get_directories_at(directory):
        out.append_array(user_files(directory + "/" + name))
    out.sort()
    return out

func asset_for(manifest: Dictionary, path: String) -> Variant:
    return manifest.assets.get(path.trim_prefix(Lib.OUT_ROOT + "/"))

## What a user file uses from generator-owned assets.
func describe(path: String) -> Dictionary:
    var entry := {"sha256": Lib.sha256(path), "depends": [], "base_scene": "", "node_uses": [], "track_uses": []}
    for target in dependency_paths(path):
        if target.begins_with(Lib.OUT_ROOT + "/") or target.begins_with("res://generated/"):
            entry.depends.append(target)
    var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
    if resource is PackedScene:
        var state := (resource as PackedScene).get_state()
        var base := state.get_node_instance(0)
        if base != null: entry.base_scene = base.resource_path
        for node in state.get_node_count():
            var use := {"node": str(state.get_node_path(node)), "new_node": state.get_node_type(node) != &"" and node > 0, "blend_shapes": [], "surfaces": [], "libraries": []}
            for property in state.get_node_property_count(node):
                var name := str(state.get_node_property_name(node, property))
                if name.begins_with("blend_shapes/"): use.blend_shapes.append(name.trim_prefix("blend_shapes/"))
                elif name.begins_with("surface_material_override/"): use.surfaces.append(int(name.trim_prefix("surface_material_override/")))
                elif name.begins_with("libraries/"): use.libraries.append(name.trim_prefix("libraries/"))
            if node > 0 and (not use.blend_shapes.is_empty() or not use.surfaces.is_empty() or not use.libraries.is_empty() or not use.new_node):
                entry.node_uses.append(use)
    elif resource is AnimationLibrary:
        var library := resource as AnimationLibrary
        for clip_name in library.get_animation_list():
            var clip := library.get_animation(clip_name)
            for track in clip.get_track_count():
                var track_path := clip.track_get_path(track)
                var node_path := str(track_path).get_slice(":", 0)
                var subname := str(track_path).trim_prefix(node_path + ":")
                if clip.track_get_type(track) == Animation.TYPE_BLEND_SHAPE:
                    entry.track_uses.append({"clip": str(clip_name), "node": node_path, "blend_shape": subname})
                elif node_path.contains("/exact_") or node_path.contains("/close_"):
                    entry.track_uses.append({"clip": str(clip_name), "node": node_path, "property": subname})
    return entry

func adopt(manifest: Dictionary) -> int:
    var lock := {"tool": "spikes/001-animation-morph/godot/overrides.gd", "generator": manifest.generator, "files": {}}
    for path in user_files():
        var entry := describe(path)
        entry["signatures"] = {}
        for target in entry.depends:
            var asset: Variant = asset_for(manifest, target)
            if asset != null: entry.signatures[target] = asset.signature
        lock.files[path] = entry
    Lib.write_json(LOCK, lock)
    print("overrides adopt: %d user files recorded in %s" % [lock.files.size(), LOCK])
    return 0

func check(manifest: Dictionary, tag: String) -> int:
    var lock: Variant = Lib.read_json(LOCK) if FileAccess.file_exists(LOCK) else null
    if not (lock is Dictionary):
        push_error("overrides check: nothing adopted")
        return 2
    var report := {"tag": tag, "generator_manifest_tag": manifest.get("tag", ""), "files": {}, "summary": {"compatible": 0, "compatible_after_regeneration": 0, "incompatible": 0, "user_bytes_changed": 0}}
    # Uses are validated against an instance of each user scene's CURRENT base.
    var scenes := {}
    for path in lock.files:
        var entry: Dictionary = lock.files[path]
        var result := {"bytes_unchanged": FileAccess.file_exists(path) and Lib.sha256(path) == entry.sha256, "problems": [], "regenerated_dependencies": [], "status": "compatible"}
        if not result.bytes_unchanged: report.summary.user_bytes_changed += 1
        for target in entry.depends:
            if not FileAccess.file_exists(target):
                result.problems.append("dependency missing: " + target)
                continue
            if entry.signatures.has(target):
                var asset: Variant = asset_for(manifest, target)
                if asset == null: result.problems.append("no longer a generator asset: " + target)
                elif asset.signature != entry.signatures[target]: result.regenerated_dependencies.append(target)
        if not str(entry.base_scene).is_empty():
            var base := instance_of(entry.base_scene, scenes)
            if base == null:
                result.problems.append("base scene cannot be loaded: " + str(entry.base_scene))
            else:
                for use in entry.node_uses:
                    if use.new_node: continue
                    var node := base.get_node_or_null(str(use.node).trim_prefix("./"))
                    if node == null:
                        result.problems.append("node no longer in the base: " + str(use.node))
                        continue
                    var mesh := (node as MeshInstance3D).mesh as ArrayMesh if node is MeshInstance3D else null
                    for shape in use.blend_shapes:
                        if mesh == null or not has_shape(mesh, shape):
                            result.problems.append("blend shape %s no longer on %s" % [shape, use.node])
                    for surface in use.surfaces:
                        if mesh == null or int(surface) >= mesh.get_surface_count():
                            result.problems.append("surface %d no longer on %s" % [int(surface), use.node])
        lock.files[path]["_result"] = result
        report.files[path] = result
    # Animation track targets resolve against the user scene(s) that carry the library.
    for path in lock.files:
        var entry: Dictionary = lock.files[path]
        if entry.track_uses.is_empty(): continue
        var result: Dictionary = report.files[path]
        var host := host_scene(lock, path, scenes)
        if host == null:
            result.problems.append("no loadable scene carries this library")
            continue
        var missing := {}
        for use in entry.track_uses:
            var node := host.get_node_or_null(str(use.node))
            var what := ""
            if node == null:
                what = "track node missing: %s" % use.node
            elif use.has("blend_shape"):
                var mesh := (node as MeshInstance3D).mesh as ArrayMesh if node is MeshInstance3D else null
                if mesh == null or not has_shape(mesh, use.blend_shape): what = "track blend shape missing: %s:%s" % [use.node, use.blend_shape]
            if not what.is_empty() and not missing.has(what):
                missing[what] = true
                result.problems.append(what)
    for path in report.files:
        var result: Dictionary = report.files[path]
        if not result.problems.is_empty(): result.status = "incompatible"
        elif not result.regenerated_dependencies.is_empty(): result.status = "compatible_after_regeneration"
        report.summary[result.status] += 1
    for scene in scenes.values():
        if scene != null: scene.free()
    Lib.write_json("res://report/override-check%s.json" % ("-" + tag if not tag.is_empty() else ""), report)
    Lib.write_json(Lib.OUT_ROOT + "/override-status.json", report)
    print("overrides check%s: %s" % [" " + tag if not tag.is_empty() else "", JSON.stringify(report.summary)])
    for path in report.files:
        for problem in report.files[path].problems:
            print("  INCOMPATIBLE %s: %s" % [path, problem])
    return 0

func has_shape(mesh: ArrayMesh, name: String) -> bool:
    for shape in mesh.get_blend_shape_count():
        if str(mesh.get_blend_shape_name(shape)) == name: return true
    return false

func instance_of(path: String, cache: Dictionary) -> Node:
    if not cache.has(path):
        var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene if FileAccess.file_exists(path) else null
        cache[path] = Lib.presentation_actor(scene) if scene != null else null
    return cache[path]

## The generated base of a user scene that references this user library.
func host_scene(lock: Dictionary, library_path: String, cache: Dictionary) -> Node:
    for path in lock.files:
        var entry: Dictionary = lock.files[path]
        if str(entry.base_scene).is_empty(): continue
        if library_path in dependency_paths(path):
            return instance_of(entry.base_scene, cache)
    return null

## ResourceLoader lists a dependency as "uid::type::path" or as a bare path.
func dependency_paths(path: String) -> Array[String]:
    var out: Array[String] = []
    for dependency in ResourceLoader.get_dependencies(path):
        var text := str(dependency)
        out.append(text.get_slice("::", 2) if text.contains("::") else text)
    return out
