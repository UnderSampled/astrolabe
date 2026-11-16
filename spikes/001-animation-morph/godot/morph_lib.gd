extends RefCounted
## Shared helpers of the animation-morph spike tools (build side and preview).

const OUT_ROOT := "res://modern/animation-morph"
const GENERATOR := "astrolabe-spike-animation-morph"
const GENERATOR_VERSION := 1

## Native key times are stored as 32-bit floats; classic keys are `k / fps`
## rounded that way. New keys use the same rounding so both switch together.
static func f32(value: float) -> float:
    return PackedFloat32Array([value])[0]

static func frame_times(frames: int, fps: float) -> PackedFloat64Array:
    var times := PackedFloat64Array()
    for frame in frames:
        times.append(f32(float(frame) / maxf(fps, 1.0)))
    return times

## The converter's UID scheme (src/godot/engine.rs `resource_uid`): the first 16
## hex digits of SHA-256 of the project-relative path, masked to 63 bits.
static func uid_for(resource_path: String) -> int:
    var relative := resource_path.trim_prefix("res://")
    var hex := relative.sha256_text()
    var high := hex.substr(0, 8).hex_to_int() & 0x7FFFFFFF
    var low := hex.substr(8, 8).hex_to_int()
    return (high << 32) | low

static func register_uid(resource_path: String) -> int:
    var id := uid_for(resource_path)
    if ResourceUID.has_id(id):
        ResourceUID.set_id(id, resource_path)
    else:
        ResourceUID.add_id(id, resource_path)
    return id

static func ensure_directory(resource_path: String) -> void:
    DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(resource_path.get_base_dir()))

## Save with the path-derived UID. Text resources get stable ext/sub-resource
## ids afterwards: ResourceSaver invents random id suffixes on every save, and
## regenerated files must be byte-identical when nothing changed.
static func save_resource(resource: Resource, resource_path: String, flags: int = 0) -> Error:
    ensure_directory(resource_path)
    register_uid(resource_path)
    var error := ResourceSaver.save(resource, resource_path, flags | ResourceSaver.FLAG_CHANGE_PATH)
    if error != OK: return error
    if resource_path.ends_with(".tres") or resource_path.ends_with(".tscn"):
        stabilize_ids(resource_path)
    return OK

static func stabilize_ids(resource_path: String) -> void:
    var text := FileAccess.get_file_as_string(resource_path)
    var pattern := RegEx.new()
    pattern.compile("\\[(ext_resource|sub_resource) [^\\]]*\\bid=\"([^\"]+)\"")
    var renames := {}
    for found in pattern.search_all(text):
        var kind := found.get_string(1)
        var old := found.get_string(2)
        if not renames.has(old):
            renames[old] = "%s_%d" % ["ext" if kind == "ext_resource" else "sub", renames.size() + 1]
    # References are by path, as in the converter's own text output; a fresh
    # process has no UID cache for generated files and would warn on each one.
    var uid := RegEx.new()
    uid.compile("(\\[ext_resource [^\\]]*?) uid=\"uid://[a-z0-9]+\"")
    text = uid.sub(text, "$1", true)
    for old in renames:
        text = text.replace(" id=\"%s\"]" % old, " id=\"%s\"]" % renames[old])
        text = text.replace("ExtResource(\"%s\")" % old, "ExtResource(\"%s\")" % renames[old])
        text = text.replace("SubResource(\"%s\")" % old, "SubResource(\"%s\")" % renames[old])
    var file := FileAccess.open(resource_path, FileAccess.WRITE)
    file.store_string(text)
    file.close()

static func read_json(resource_path: String) -> Variant:
    var text := FileAccess.get_file_as_string(resource_path)
    return JSON.parse_string(text)

static func write_json(resource_path: String, value: Variant) -> void:
    ensure_directory(resource_path)
    var file := FileAccess.open(resource_path, FileAccess.WRITE)
    file.store_string(JSON.stringify(value, " ", true))
    file.close()

static func sha256(resource_path: String) -> String:
    return FileAccess.get_sha256(resource_path)

## Slot shown at every source frame of a channel (-1: none), from native keys.
static func frame_slots(animation: Animation, channel: String, times: PackedFloat64Array) -> PackedInt32Array:
    var slots := PackedInt32Array()
    var track := animation.find_track(NodePath("Channels/channel_%s:active_part" % channel), Animation.TYPE_VALUE)
    for time in times:
        var slot := -1
        if track >= 0:
            var part := str(animation.value_track_interpolate(track, time))
            if part.begins_with("part_"): slot = int(part.trim_prefix("part_"))
        slots.append(slot)
    return slots

static func frame_values(animation: Animation, path: String, times: PackedFloat64Array, fallback: Variant) -> Array:
    var values := []
    var track := animation.find_track(NodePath(path), Animation.TYPE_VALUE)
    for time in times:
        values.append(animation.value_track_interpolate(track, time) if track >= 0 and animation.track_get_key_count(track) > 0 else fallback)
    return values

## Presentation-only copy of an accepted actor: gameplay children are removed
## before it enters the tree. Animation playback keeps using the runtime's own
## `character.gd` advance.
static func presentation_actor(scene: PackedScene) -> Node3D:
    var actor := scene.instantiate() as Node3D
    for name in ["Brain", "SourceCamera"]:
        var child := actor.get_node_or_null(name)
        if child != null:
            actor.remove_child(child)
            child.free()
    return actor

## Hide every node the alternates add, before a clip from any library starts.
## A classic clip has no keys for them, and an older user-owned clip may not
## key nodes that a later generation added; each alternate clip then shows what
## it uses. This is the whole presentation-switch seam besides choosing the clip.
static func reset_alternates(actor: Node3D) -> void:
    for node in actor.get_node("Channels").find_children("*", "Node3D", true, false):
        if node.has_meta("morph_group"): (node as Node3D).visible = false
        elif node.has_meta("tween_parts"): node.set("shown", &"")

## What one MeshInstance3D draws right now, as plain arrays per surface.
## Blend shapes are evaluated on the CPU with the mesh's own blend mode:
## normalized `base * (1 - sum w) + sum w * shape`, relative `base + sum w * shape`.
static func drawn_surfaces(instance: MeshInstance3D) -> Array:
    var mesh := instance.mesh as ArrayMesh
    var out := []
    if mesh == null: return out
    var weights := PackedFloat32Array()
    var total := 0.0
    for shape in mesh.get_blend_shape_count():
        weights.append(instance.get_blend_shape_value(shape))
        total += weights[shape]
    for surface in mesh.get_surface_count():
        var arrays := mesh.surface_get_arrays(surface)
        var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
        var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
        if mesh.get_blend_shape_count() > 0 and total != 0.0:
            var shapes := mesh.surface_get_blend_shape_arrays(surface)
            var active := 0
            var only := -1
            for shape in weights.size():
                if weights[shape] != 0.0:
                    active += 1
                    only = shape
            var normalized := mesh.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED
            if normalized and active == 1 and weights[only] == 1.0:
                # One shape at weight one: 0 * base + 1 * shape, the shape itself.
                positions = shapes[only][Mesh.ARRAY_VERTEX]
                if not normals.is_empty(): normals = shapes[only][Mesh.ARRAY_NORMAL]
            else:
                var base_weight := (1.0 - total) if normalized else 1.0
                var blended := PackedVector3Array()
                var blended_normals := PackedVector3Array()
                blended.resize(positions.size())
                blended_normals.resize(normals.size())
                for index in positions.size():
                    var point := positions[index] * base_weight
                    var normal := (normals[index] * base_weight) if not normals.is_empty() else Vector3.ZERO
                    for shape in weights.size():
                        if weights[shape] == 0.0: continue
                        point += (shapes[shape][Mesh.ARRAY_VERTEX] as PackedVector3Array)[index] * weights[shape]
                        if not normals.is_empty():
                            normal += (shapes[shape][Mesh.ARRAY_NORMAL] as PackedVector3Array)[index] * weights[shape]
                    blended[index] = point
                    if not normals.is_empty(): blended_normals[index] = normal.normalized()
                positions = blended
                normals = blended_normals
        var material := instance.get_active_material(surface)
        out.append({
            "name": mesh.surface_get_name(surface),
            "positions": positions,
            "normals": normals,
            "uvs": arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array(),
            "colors": arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray(),
            "custom0": arrays[Mesh.ARRAY_CUSTOM0] if arrays[Mesh.ARRAY_CUSTOM0] != null else PackedFloat32Array(),
            "material": material.resource_path if material != null else "",
            "primitive": mesh.surface_get_primitive_type(surface),
        })
    return out

## Every visible mesh under the actor's channels (or only the named channels),
## in actor space.
static func drawn_instances(actor: Node3D, only_channels: Dictionary = {}) -> Array:
    var out := []
    var channels := actor.get_node("Channels")
    var inverse := actor.global_transform.affine_inverse()
    var roots: Array[Node] = []
    if only_channels.is_empty():
        roots.append(channels)
    else:
        for channel in only_channels:
            var node := channels.get_node_or_null("channel_%s" % channel)
            if node != null: roots.append(node)
    var meshes: Array[Node] = []
    for root in roots:
        meshes.append_array(root.find_children("*", "MeshInstance3D", true, false))
    for node in meshes:
        var instance := node as MeshInstance3D
        if not instance.is_visible_in_tree() or instance.mesh == null: continue
        if instance.mesh.get_surface_count() == 0: continue
        out.append({
            "node": instance,
            "channel": channel_of(actor, instance).trim_prefix("channel_"),
            "transform": inverse * instance.global_transform,
            "layers": instance.layers,
            "transparency": instance.transparency,
            "cast_shadow": instance.cast_shadow,
            "surfaces": drawn_surfaces(instance),
        })
    return out

## The rotation factor of the polar decomposition (basis = rotation * symmetric
## stretch), by Higham's iteration; a mirrored basis is factored with its sign.
static func polar_rotation(basis: Basis) -> Basis:
    var sign := -1.0 if basis.determinant() < 0.0 else 1.0
    var rotation := Basis(basis.x * sign, basis.y * sign, basis.z * sign)
    for iteration in 40:
        var inverse := rotation.inverse().transposed()
        var next := Basis((rotation.x + inverse.x) * 0.5, (rotation.y + inverse.y) * 0.5, (rotation.z + inverse.z) * 0.5)
        var change := (next.x - rotation.x).length() + (next.y - rotation.y).length() + (next.z - rotation.z).length()
        rotation = next
        if change < 0.0000001: break
    return rotation.orthonormalized()

## Actor-space bounds of the vertices the channels draw right now (blend
## shapes evaluated), so they move exactly as the drawing does.
static func drawn_bounds(actor: Node3D, only: Dictionary) -> AABB:
    var box := AABB()
    var any := false
    for drawn in drawn_instances(actor, only):
        var transform: Transform3D = drawn.transform
        for surface in drawn.surfaces:
            for point in (surface.positions as PackedVector3Array):
                var world := transform * point
                if not any:
                    box = AABB(world, Vector3.ZERO)
                    any = true
                else: box = box.expand(world)
    return box

static func channel_of(actor: Node3D, node: Node) -> String:
    var path := str(actor.get_node("Channels").get_path_to(node))
    return path.get_slice("/", 0)

## Order-independent identity of everything drawn: one string per triangle with
## its transformed corner positions, normals, UVs, colours, custom data,
## material and instance state, rotated to a canonical first corner. Two
## representations draw the same thing exactly when these sorted lists match.
static func triangle_keys(actor: Node3D, only_channels: Dictionary = {}) -> PackedStringArray:
    var keys := PackedStringArray()
    for drawn in drawn_instances(actor, only_channels):
        var transform: Transform3D = drawn.transform
        var state := "%s|%d|%s|%d" % [drawn.channel, drawn.layers, var_to_str(drawn.transparency), drawn.cast_shadow]
        for surface in drawn.surfaces:
            var positions: PackedVector3Array = surface.positions
            for start in range(0, positions.size(), 3):
                var corners := PackedStringArray()
                for corner in 3:
                    var index := start + corner
                    var text := var_to_str(transform * positions[index])
                    if not surface.normals.is_empty(): text += var_to_str(transform.basis * surface.normals[index])
                    if not surface.uvs.is_empty(): text += var_to_str(surface.uvs[index])
                    if not surface.colors.is_empty(): text += var_to_str(surface.colors[index])
                    if not surface.custom0.is_empty():
                        text += var_to_str(surface.custom0.slice(index * 4, index * 4 + 4))
                    corners.append(text)
                # A zero-area triangle draws nothing in either representation.
                if positions[start] == positions[start + 1] and positions[start + 1] == positions[start + 2]: continue
                var first := 0
                for corner in 3:
                    if corners[corner] < corners[first]: first = corner
                keys.append("%s|%s|%s|%s|%s" % [state, surface.material, corners[first], corners[(first + 1) % 3], corners[(first + 2) % 3]])
    keys.sort()
    return keys
