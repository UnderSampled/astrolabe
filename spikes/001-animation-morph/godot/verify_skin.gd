extends SceneTree
## Check of the consolidated (skinned) alternate written by skin.gd.
##
##  A. Every source frame of every clip, stepped library: the frame meshes the
##     skeleton shows are exactly the parts the accepted actor shows, and each
##     is drawn where the original draws it. Skinning is evaluated on the CPU
##     the way Godot does it (bone global pose * bind * vertex, normals by the
##     same matrix); positions, normals, UVs, colours and materials are compared
##     per vertex with the original part.
##  B. Between source frames, smooth library, on the clips with most tweened
##     changes and Hype's state_361: the merged mesh against the per-part tween
##     (the verified `smooth` alternate) at 1/4, 1/2 and 3/4 of each interval.
##     The tween's composition differs only where a bone's parent is not the
##     frame's source parent, so the distance is reported per cause.
##
##   godot --headless --path <preview> --script res://spike/verify_skin.gd -- --rig <key> [--between-clips 6]

const Lib := preload("res://spike/morph_lib.gd")
const POSITION_TOLERANCE := 0.0005    # metres; skinning reorders the float products (measured max 0.15 mm)
# Both tweens hit every source key and the per-part tween's curve sub-keys; in
# between, bone poses slerp parent-relative while the per-part tween is straight.
const BETWEEN_TOLERANCE := 0.05       # metres
const NORMAL_TOLERANCE := 1.0         # degrees; a "conformal" skin matrix may still stretch 1%

func _initialize() -> void:
    var code: int = await run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key := ""
    var between_clips := 6
    var i := 0
    while i < args.size():
        match args[i]:
            "--rig": key = args[i + 1]; i += 1
            "--between-clips": between_clips = int(args[i + 1]); i += 1
        i += 1
    var report: Dictionary = Lib.read_json("res://report/skin.json")
    var entry := {}
    for item in report.rigs:
        if item.rig == key: entry = item
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    if entry.is_empty() or rig.is_empty():
        push_error("verify_skin: no skin output for " + key)
        return 2
    var started := Time.get_ticks_msec()
    var directory := Lib.OUT_ROOT + "/" + str(rig.library).trim_prefix("res://generated/hype/").get_base_dir()
    var classic := Lib.presentation_actor(load(rig.actors[0]))
    var parts := Lib.presentation_actor(load("%s/actors/%s" % [directory, str(rig.actors[0]).get_file()]))
    var skinned := (load(entry.scene) as PackedScene).instantiate() as Node3D
    for actor in [classic, parts]:
        actor.set("suppress_cues", true)
    for actor in [classic, parts, skinned]: get_root().add_child(actor)
    await process_frame
    for actor in [classic, parts]:
        actor.set_process(false)
        actor.set_physics_process(false)
    var player_classic := classic.get_node("AnimationPlayer") as AnimationPlayer
    var player_parts := parts.get_node("AnimationPlayer") as AnimationPlayer
    var player_skinned := skinned.get_node("AnimationPlayer") as AnimationPlayer
    var skeleton := skinned.get_node("Skeleton") as Skeleton3D
    var meshes := [skinned.get_node("Body"), skinned.get_node("Morphs")]
    var units: Array = skinned.get_meta("units")
    var unit_of := {}
    for index in units.size():
        for slot in units[index].slots: unit_of["%s|%d" % [units[index].channel, int(slot)]] = index

    # Organization, before and after.
    var organization := {"classic_mesh_instances": classic.find_children("*", "MeshInstance3D", true, false).size(),
        "classic_channel_nodes": classic.get_node("Channels").get_child_count(),
        "skinned_mesh_instances": skinned.find_children("*", "MeshInstance3D", true, false).size(),
        "skinned_surfaces": 0, "bones": skeleton.get_bone_count(),
        "fallback_units": units.filter(func(u): return str(u.get("fallback", "")) != "").size(), "merged_units": units.filter(func(u): return str(u.get("fallback", "")) == "").size()}
    for instance in meshes: organization.skinned_surfaces += ((instance as MeshInstance3D).mesh as ArrayMesh).get_surface_count()
    organization["skinned_merged_mesh_instances"] = meshes.size()

    var at_frames := {"clips": 0, "frames": 0, "unit_set_mismatches": 0, "vertices": 0, "max_position_error": 0.0, "max_normal_degrees": 0.0,
        "uv_mismatches": 0, "color_mismatches": 0, "material_mismatches": 0, "position_failures": 0, "normal_failures": 0,
        "stretched_vertices": 0, "stretched_normals_beyond_tolerance": 0, "stretched_max_normal_degrees": 0.0,
        "sprite_checks": 0, "sprite_mismatches": 0, "max_sprite_error": 0.0}
    var problems := []
    var stepped := player_skinned.get_animation_library(&"skinned")
    var names := stepped.get_animation_list()
    for name in names:
        var animation := stepped.get_animation(name)
        var frames := int(animation.get_meta("source_frames", 1))
        var times := Lib.frame_times(frames, float(animation.get_meta("source_fps", 0.0)))
        player_classic.play(name)
        player_skinned.play(StringName("skinned/" + str(name)))
        at_frames.clips += 1
        for frame in frames:
            player_classic.seek(times[frame], true, true)
            player_skinned.seek(times[frame], true, true)
            at_frames.frames += 1
            compare_frame(classic, skeleton, meshes, units, unit_of, at_frames, problems, "%s frame %d" % [name, frame])

    # B. Between frames: merged tween against the per-part tween.
    var smooth_library := player_skinned.get_animation_library(&"skinned_smooth")
    var ranked := []
    var part_library := player_parts.get_animation_library(&"smooth")
    for name in smooth_library.get_animation_list():
        if not part_library.has_animation(name): continue
        ranked.append([int(part_library.get_animation(name).get_meta("tween_mesh_changes_tweened", 0)), str(name)])
    ranked.sort_custom(func(a, b): return a[0] > b[0])
    var chosen := ranked.slice(0, between_clips).map(func(item): return item[1])
    if smooth_library.has_animation(&"state_361") and not chosen.has("state_361"): chosen.append("state_361")
    var between := {"clips": chosen, "samples": 0, "max_distance": 0.0, "worst": "", "max_distance_hierarchy_kept": 0.0, "max_distance_flattened": 0.0,
        "per_clip": {}, "per_channel": {}}
    var parents: Dictionary = entry.parents
    for name in chosen:
        var animation := smooth_library.get_animation(StringName(name))
        var frames := int(animation.get_meta("source_frames", 1))
        var times := Lib.frame_times(frames, float(animation.get_meta("source_fps", 0.0)))
        Lib.reset_alternates(parts)
        player_parts.play(StringName("smooth/" + name))
        reset_weights(meshes)
        player_skinned.play(StringName("skinned_smooth/" + name))
        var worst_clip := 0.0
        for frame in frames:
            var span: float = (times[frame + 1] - times[frame]) if frame + 1 < frames else (animation.length - times[frame])
            for alpha in [0.25, 0.5, 0.75]:
                var time: float = times[frame] + span * alpha
                if time >= animation.length: continue
                player_parts.seek(time, true, true)
                player_skinned.seek(time, true, true)
                between.samples += 1
                var distances := unit_distances(parts, skeleton, meshes, units, unit_of)
                for unit_id in distances:
                    var distance: float = distances[unit_id]
                    var channel: String = unit_id.get_slice("_", 0).trim_prefix("c")
                    var source_parent := source_parent_of(rig, name, channel, frame)
                    if source_parent == str(parents.get(channel, "")):
                        between.max_distance_hierarchy_kept = maxf(between.max_distance_hierarchy_kept, distance)
                    else:
                        between.max_distance_flattened = maxf(between.max_distance_flattened, distance)
                    worst_clip = maxf(worst_clip, distance)
                    between.per_channel[channel] = maxf(float(between.per_channel.get(channel, 0.0)), distance)
                    if distance > between.max_distance:
                        between.max_distance = distance
                        between.worst = "%s frame %d+%.2f %s (source parent %s, bone parent %s)" % [name, frame, alpha, unit_id, source_parent, str(parents.get(channel, ""))]
        between.per_clip[name] = worst_clip

    var result := {"rig": key, "organization": organization, "A_source_frames": at_frames, "B_between_frames": between, "first_problems": problems,
        "seconds": (Time.get_ticks_msec() - started) / 1000.0}
    Lib.write_json("res://report/verify-skin-%s.json" % key, result)
    var failed: bool = at_frames.unit_set_mismatches > 0 or at_frames.position_failures > 0 or at_frames.normal_failures > 0
    failed = failed or between.max_distance > BETWEEN_TOLERANCE
    failed = failed or at_frames.sprite_mismatches > 0 or at_frames.stretched_normals_beyond_tolerance > 0
    failed = failed or at_frames.uv_mismatches > 0 or at_frames.color_mismatches > 0 or at_frames.material_mismatches > 0
    print("verify_skin %s: organization %s; A %d clips, %d frames: %d unit-set, %d position (max %s m), %d normal (max %.3f deg; stretched keys: %d of %d vertices beyond %.1f deg, max %.1f), %d UV, %d colour, %d material mismatches over %d vertices, %d sprite mismatches over %d checks; B %d samples on %d clips: max %.4f m from the per-part tween (%.4f where the bone keeps the source parent, %.4f where flattened), worst %s: %s" % [
        key, JSON.stringify(organization), at_frames.clips, at_frames.frames, at_frames.unit_set_mismatches, at_frames.position_failures, str(at_frames.max_position_error),
        at_frames.normal_failures, at_frames.max_normal_degrees, at_frames.stretched_normals_beyond_tolerance, at_frames.stretched_vertices, NORMAL_TOLERANCE, at_frames.stretched_max_normal_degrees, at_frames.uv_mismatches, at_frames.color_mismatches, at_frames.material_mismatches, at_frames.vertices, at_frames.sprite_mismatches, at_frames.sprite_checks,
        between.samples, chosen.size(), between.max_distance, between.max_distance_hierarchy_kept, between.max_distance_flattened, between.worst, "FAILED" if failed else "ok"])
    return 1 if failed else 0

func reset_weights(meshes: Array) -> void:
    for instance in meshes:
        var node := instance as MeshInstance3D
        for shape in (node.mesh as ArrayMesh).get_blend_shape_count(): node.set_blend_shape_value(shape, 0.0)

func source_parent_of(rig: Dictionary, clip: String, channel: String, frame: int) -> String:
    var runs: Array = rig.get("tween_parents", {}).get(clip, {}).get(channel, [])
    var at := 0
    for run in runs:
        at += int(run[1])
        if frame < at: return str(run[0])
    return ""

## What the skinned actor draws, per unit: [positions, normals, uvs, colors, material] in actor space.
## Does a skin matrix scale every direction alike (then Godot's skinned
## normals are exact)? Columns of equal length and at right angles.
static func conformal(basis: Basis) -> bool:
    var lengths := Vector3(basis.x.length(), basis.y.length(), basis.z.length())
    var low := minf(lengths.x, minf(lengths.y, lengths.z))
    if low <= 0.0: return true  # collapsed: draws nothing
    var high := maxf(lengths.x, maxf(lengths.y, lengths.z))
    var skew := maxf(absf(basis.x.dot(basis.y)) / (lengths.x * lengths.y), maxf(absf(basis.x.dot(basis.z)) / (lengths.x * lengths.z), absf(basis.y.dot(basis.z)) / (lengths.y * lengths.z)))
    return high / low <= 1.01 and skew <= 0.005

func skinned_units(skeleton: Skeleton3D, meshes: Array, units: Array) -> Dictionary:
    var out := {}
    var to_actor := (skeleton.get_parent() as Node3D).global_transform.affine_inverse() * skeleton.global_transform
    for instance in meshes:
        var node := instance as MeshInstance3D
        var mesh := node.mesh as ArrayMesh
        var drawn := Lib.drawn_surfaces(node)
        var skin := node.skin
        for range in mesh.get_meta("units"):
            var unit_id: String = range[0]
            var surface: int = range[1]
            var start: int = range[2]
            var count: int = range[3]
            if skeleton.get_bone_pose_scale(skeleton.find_bone(unit_id)).x < 0.5: continue  # hidden (or its copy shows)
            var bind_index := -1
            for b in skin.get_bind_count():
                if skin.get_bind_name(b) == StringName(unit_id): bind_index = b
            var matrix := to_actor * skeleton.get_bone_global_pose(skeleton.find_bone(unit_id)) * skin.get_bind_pose(bind_index)
            var arrays := mesh.surface_get_arrays(surface)
            var item: Array = out.get(unit_id, [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray(), [], true])
            item[5] = conformal(matrix.basis)
            var positions: PackedVector3Array = drawn[surface].positions
            var normals: PackedVector3Array = drawn[surface].normals
            for index in range(start, start + count):
                item[0].append(matrix * positions[index])
                item[1].append((matrix.basis * normals[index]).normalized())
                item[2].append((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array)[index])
                item[3].append((arrays[Mesh.ARRAY_COLOR] as PackedColorArray)[index])
            item[4].append(mesh.surface_get_material(surface))
            out[unit_id] = item
    # Fallbacks: ordinary mesh instances on the unit's bone.
    for unit in units:
        if str(unit.get("fallback", "")) == "" and not bool(unit.get("stretch_copy", false)): continue
        var attachment := skeleton.get_node(str(unit.id))
        for instance in attachment.get_children():
            var node := instance as MeshInstance3D
            if not node.visible: continue
            var matrix := to_actor * skeleton.get_bone_global_pose(skeleton.find_bone((attachment as BoneAttachment3D).bone_name)) * node.transform
            var normal_basis := matrix.basis.inverse().transposed()
            var item: Array = out.get(unit.id, [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray(), [], true])
            var surfaces := Lib.drawn_surfaces(node)
            for surface in surfaces.size():
                for point in (surfaces[surface].positions as PackedVector3Array): item[0].append(matrix * point)
                for normal in (surfaces[surface].normals as PackedVector3Array): item[1].append((normal_basis * normal).normalized())
                item[2].append_array(surfaces[surface].uvs)
                item[3].append_array(surfaces[surface].colors)
                item[4].append(node.get_active_material(surface))
            out[unit.id] = item
    return out

## A leaf bone's own scale: 1 while its frame mesh is shown, 0 otherwise.
func unit_scale(skeleton: Skeleton3D, unit_id: String) -> float:
    return skeleton.get_bone_pose_scale(skeleton.find_bone(unit_id)).x

## Source frame: units shown == classic parts shown, and drawn the same.
func compare_frame(classic: Node3D, skeleton: Skeleton3D, meshes: Array, units: Array, unit_of: Dictionary, at: Dictionary, problems: Array, where: String) -> void:
    var expected := {}
    var expected_sprites := {}
    for drawn in Lib.drawn_instances(classic):
        var part := (drawn.node as Node).get_parent()
        while part != null and not str(part.name).begins_with("part_"): part = part.get_parent()
        if part == null: continue
        var index: int = unit_of.get("%s|%d" % [drawn.channel, int(str(part.name).trim_prefix("part_"))], -1)
        if index < 0:
            at.unit_set_mismatches += 1
            if problems.size() < 8: problems.append("A %s: classic part %s of channel %s has no unit" % [where, part.name, drawn.channel])
            continue
        if not ((drawn.node as MeshInstance3D).mesh is ArrayMesh):
            # A sprite view: where it hangs and what it draws.
            var view := drawn.node as MeshInstance3D
            var list: Array = expected_sprites.get(units[index].id, [])
            list.append([drawn.transform, sprite_signature(view)])
            expected_sprites[units[index].id] = list
            continue
        var item: Array = expected.get(units[index].id, [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray(), []])
        var transform: Transform3D = drawn.transform
        var normal_basis := transform.basis.inverse().transposed()
        var instance := drawn.node as MeshInstance3D
        for surface in drawn.surfaces:
            for point in (surface.positions as PackedVector3Array): item[0].append(transform * point)
            for normal in (surface.normals as PackedVector3Array): item[1].append((normal_basis * normal).normalized())
            item[2].append_array(surface.uvs)
            item[3].append_array(surface.colors)
        for surface in instance.mesh.get_surface_count(): item[4].append(instance.get_active_material(surface))
        expected[units[index].id] = item
    var shown := {}
    var got_sprites := skinned_sprites(skeleton, units)
    for unit in units:
        if got_sprites.has(unit.id): shown[unit.id] = true
        if str(unit.get("fallback", "")) != "" or bool(unit.get("stretch_copy", false)):
            if (skeleton.get_node(str(unit.id)).get_child(0) as Node3D).visible: shown[unit.id] = true
        if bool(unit.get("merged", false)) and unit_scale(skeleton, unit.id) > 0.5:
            if shown.has(unit.id) and not got_sprites.has(unit.id):
                at.unit_set_mismatches += 1
                if problems.size() < 8: problems.append("A %s %s: merged geometry and its copy both shown" % [where, unit.id])
            shown[unit.id] = true
    for unit_id in expected_sprites: expected[unit_id] = expected.get(unit_id, [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray(), []])
    # Sprites: the same views, at the same place, drawing the same quad and texture.
    for unit_id in expected_sprites:
        var want: Array = expected_sprites[unit_id]
        var have: Array = got_sprites.get(unit_id, [])
        at.sprite_checks += 1
        if want.size() != have.size():
            at.sprite_mismatches += 1
            if problems.size() < 8: problems.append("A %s %s: %d sprite views, original %d" % [where, unit_id, have.size(), want.size()])
            continue
        for k in want.size():
            var error := transform_error(want[k][0], have[k][0])
            at.max_sprite_error = maxf(at.max_sprite_error, error)
            if error > POSITION_TOLERANCE or want[k][1] != have[k][1]:
                at.sprite_mismatches += 1
                if problems.size() < 8: problems.append("A %s %s sprite %d: error %s, %s against %s" % [where, unit_id, k, str(error), have[k][1], want[k][1]])
    if shown.keys().size() != expected.keys().size() or not shown.keys().all(func(u): return expected.has(u)):
        at.unit_set_mismatches += 1
        if problems.size() < 8: problems.append("A %s: shown %s, original %s" % [where, str(shown.keys()), str(expected.keys())])
    var got := skinned_units(skeleton, meshes, units)
    for unit_id in expected:
        if not got.has(unit_id): continue
        var want: Array = expected[unit_id]
        var have: Array = got[unit_id]
        if (want[0] as PackedVector3Array).size() != (have[0] as PackedVector3Array).size():
            at.position_failures += 1
            if problems.size() < 8: problems.append("A %s %s: %d vertices, original %d" % [where, unit_id, have[0].size(), want[0].size()])
            continue
        for index in (want[0] as PackedVector3Array).size():
            at.vertices += 1
            var error: float = (want[0][index] as Vector3).distance_to(have[0][index])
            at.max_position_error = maxf(at.max_position_error, error)
            if error > POSITION_TOLERANCE:
                at.position_failures += 1
                if problems.size() < 8: problems.append("A %s %s vertex %d off by %s m" % [where, unit_id, index, str(error)])
            var degrees := rad_to_deg((want[1][index] as Vector3).angle_to(have[1][index]))
            if error >= at.max_position_error: at["worst_position_at"] = "%s %s" % [where, unit_id]
            if bool(have[5]):
                if degrees > at.max_normal_degrees: at["worst_normal_at"] = "%s %s" % [where, unit_id]
                at.max_normal_degrees = maxf(at.max_normal_degrees, degrees)
                if degrees > NORMAL_TOLERANCE: at.normal_failures += 1
            else:
                # A stretched key on a merged part: Godot's skinned normal, measured.
                at.stretched_vertices += 1
                at.stretched_max_normal_degrees = maxf(at.stretched_max_normal_degrees, degrees)
                if degrees > NORMAL_TOLERANCE: at.stretched_normals_beyond_tolerance += 1
        if want[2] != have[2]: at.uv_mismatches += 1
        if (want[3] as PackedColorArray).size() > 0 and want[3] != have[3]: at.color_mismatches += 1
        if want[4] != have[4]:
            at.material_mismatches += 1
            if problems.size() < 8: problems.append("A %s %s materials differ" % [where, unit_id])

## The sprite views the skinned scene shows, per unit: [actor transform, signature].
func skinned_sprites(skeleton: Skeleton3D, units: Array) -> Dictionary:
    var out := {}
    var to_actor := (skeleton.get_parent() as Node3D).global_transform.affine_inverse() * skeleton.global_transform
    for unit in units:
        for name in unit.get("sprites", []):
            var holder := skeleton.get_node("sprites_c%s" % unit.channel) as BoneAttachment3D
            var sprite := holder.get_node(str(name)) as Node3D
            if not sprite.visible: continue
            var base := to_actor * skeleton.get_bone_global_pose(skeleton.find_bone(holder.bone_name))
            var list: Array = out.get(unit.id, [])
            for view in sprite.find_children("*", "MeshInstance3D", true, false):
                if not (view as MeshInstance3D).visible: continue
                var chain := Transform3D()
                var at: Node = view
                while at != holder:
                    chain = (at as Node3D).transform * chain
                    at = at.get_parent()
                list.append([base * chain, sprite_signature(view as MeshInstance3D)])
            out[unit.id] = list
    return out

## What a sprite view draws: its quad, material texture and billboard mode.
static func sprite_signature(view: MeshInstance3D) -> String:
    var mesh := view.mesh
    var material := view.get_active_material(0) as BaseMaterial3D
    var size: Variant = mesh.get("size")
    return "%s %s %s %s" % [mesh.get_class(), str(size), material.albedo_texture.resource_path if material and material.albedo_texture else "-", str(material.billboard_mode) if material else "-"]

func transform_error(a: Transform3D, b: Transform3D) -> float:
    var worst := a.origin.distance_to(b.origin)
    for column in 3: worst = maxf(worst, (a.basis[column] as Vector3).distance_to(b.basis[column]))
    return worst

## Per shown unit: the largest distance between a merged vertex and the same
## vertex of the per-part tween.
func unit_distances(parts: Node3D, skeleton: Skeleton3D, meshes: Array, units: Array, unit_of: Dictionary) -> Dictionary:
    var got := skinned_units(skeleton, meshes, units)
    var out := {}
    for drawn in Lib.drawn_instances(parts):
        var node := drawn.node as Node
        var slot := -1
        var at := node
        while at != null:
            var name := str(at.name)
            if name.begins_with("part_"): slot = int(name.trim_prefix("part_"))
            if name.begins_with("tween_"): slot = int(name.trim_prefix("tween_"))
            at = at.get_parent()
        var index: int = unit_of.get("%s|%d" % [drawn.channel, slot], -1)
        if index < 0 or not got.has(units[index].id): continue
        var have: PackedVector3Array = got[units[index].id][0]
        var transform: Transform3D = drawn.transform
        var points := PackedVector3Array()
        for surface in drawn.surfaces:
            for point in (surface.positions as PackedVector3Array): points.append(transform * point)
        if points.size() != have.size(): continue
        var worst := 0.0
        for k in points.size(): worst = maxf(worst, points[k].distance_to(have[k]))
        out[units[index].id] = maxf(float(out.get(units[index].id, 0.0)), worst)
    return out
