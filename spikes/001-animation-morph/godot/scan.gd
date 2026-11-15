extends SceneTree
## Inventory of the ACCEPTED classic rigs: which channel shows which original
## frame mesh (configuration slot) at which source frame of which clip.
##
## Reads actor scenes through SceneState (no gameplay scripts run), the saved
## AnimationLibraries and the payload scenes. Writes a build-side JSON report;
## nothing here is consumed at runtime.
##
##   godot --headless --path <preview> --script res://spike/scan.gd -- \
##       --level manoir [--level brigand] --out res://report/inventory.json

func _init() -> void:
    var code := run()
    quit(code)

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var levels: Array[String] = []
    var out := "res://report/inventory.json"
    var i := 0
    while i < args.size():
        if args[i] == "--level":
            levels.append(args[i + 1])
            i += 1
        elif args[i] == "--out":
            out = args[i + 1]
            i += 1
        i += 1
    if levels.is_empty():
        push_error("scan: --level required")
        return 2
    var started := Time.get_ticks_msec()
    var rigs := {}
    var payload_cache := {}
    var actor_count := 0
    for level in levels:
        for sub in ["persos", "actors"]:
            var directory := "res://generated/hype/levels/%s/%s" % [level, sub]
            var names := DirAccess.get_files_at(directory)
            names.sort()
            for file in names:
                if not file.ends_with(".tscn"): continue
                actor_count += 1
                var path := directory + "/" + file
                var rig := describe_actor(path, payload_cache)
                if rig.is_empty(): continue
                var key: String = rig.key
                if not rigs.has(key):
                    rig["level"] = level
                    rig["actors"] = []
                    rigs[key] = rig
                (rigs[key].actors as Array).append(path)
    var clip_total := 0
    for key in rigs:
        var rig: Dictionary = rigs[key]
        rig["clips"] = describe_clips(rig.library, rig.channels.keys())
        clip_total += (rig.clips as Dictionary).size()
    var report := {
        "tool": "spikes/001-animation-morph/godot/scan.gd",
        "godot": Engine.get_version_info().string,
        "levels": levels,
        "actor_scenes": actor_count,
        "rigs": rigs.values(),
        "payloads": payload_cache,
        "seconds": (Time.get_ticks_msec() - started) / 1000.0,
    }
    var file := FileAccess.open(out, FileAccess.WRITE)
    if file == null:
        push_error("scan: cannot write " + out)
        return 1
    file.store_string(JSON.stringify(report, " "))
    file.close()
    print("scan: %d actor scenes, %d rigs, %d clips, %d payloads in %.1f s -> %s" % [actor_count, rigs.size(), clip_total, payload_cache.size(), report.seconds, out])
    return 0

## One actor scene, read through its saved SceneState.
func describe_actor(path: String, payload_cache: Dictionary) -> Dictionary:
    var scene := load(path) as PackedScene
    if scene == null: return {}
    var state := scene.get_state()
    var channels := {}
    var library := ""
    var restored_library := ""
    var family := ""
    for n in state.get_node_count():
        var node_path := str(state.get_node_path(n))
        var parts := node_path.split("/")
        if n == 0:
            for p in state.get_node_property_count(n):
                if state.get_node_property_name(n, p) == &"metadata/source_family":
                    family = str(state.get_node_property_value(n, p))
        if state.get_node_name(n) == &"AnimationPlayer" and parts.size() == 2:
            for p in state.get_node_property_count(n):
                var property := state.get_node_property_name(n, p)
                var value: Variant = state.get_node_property_value(n, p)
                if property == &"libraries/" and value is Resource: library = (value as Resource).resource_path
                if property == &"libraries/restored" and value is Resource: restored_library = (value as Resource).resource_path
        # ./Channels/channel_N/part_S/payload_S
        if parts.size() == 5 and parts[1] == "Channels" and parts[3].begins_with("part_"):
            var instance := state.get_node_instance(n)
            if instance == null: continue
            var channel := parts[2].trim_prefix("channel_")
            var slot := parts[3].trim_prefix("part_")
            if not channels.has(channel): channels[channel] = {}
            channels[channel][slot] = instance.resource_path
            if not payload_cache.has(instance.resource_path):
                payload_cache[instance.resource_path] = describe_payload(instance)
    if library.is_empty(): return {}
    # A rig is one saved library plus one payload assignment.
    var signature := library + "|" + JSON.stringify(channels)
    return {
        "key": signature.sha256_text().substr(0, 16),
        "library": library,
        "restored_library": restored_library,
        "family": family,
        "channels": channels,
    }

func describe_payload(scene: PackedScene) -> Dictionary:
    var payload := scene.instantiate() as Node3D
    var info := {
        "slot": int(payload.get("original_slot")),
        "payload_transform": var_to_str(payload.transform),
        "has_action": payload.get("action") != null,
        "has_contact": payload.get_node_or_null("PhysicalContact") != null,
        "visual": null,
    }
    var visual := payload.get_node_or_null("Visual")
    if visual != null:
        var entry := {
            "class": visual.get_class(),
            "transform": var_to_str((visual as Node3D).transform),
            "children": visual.get_child_count(),
            "mesh": "",
            "surfaces": [],
        }
        if visual is MeshInstance3D:
            var instance := visual as MeshInstance3D
            entry["layers"] = instance.layers
            entry["cast_shadow"] = instance.cast_shadow
            entry["material_override"] = instance.material_override != null
            var mesh := instance.mesh as ArrayMesh
            if mesh != null:
                entry["mesh"] = mesh.resource_path
                entry["blend_shapes"] = mesh.get_blend_shape_count()
                for s in mesh.get_surface_count():
                    var material := mesh.surface_get_material(s)
                    entry.surfaces.append({
                        "name": mesh.surface_get_name(s),
                        "vertices": mesh.surface_get_array_len(s),
                        "indices": mesh.surface_get_array_index_len(s),
                        "format": mesh.surface_get_format(s),
                        "primitive": mesh.surface_get_primitive_type(s),
                        "material": material.resource_path if material != null else "",
                        "override": instance.get_surface_override_material(s) != null,
                    })
        info["visual"] = entry
    payload.free()
    return info

## Per clip and channel: the slot shown at every source frame, read from the
## saved native `active_part`/`active_opacity` keys at the frame's own time.
func describe_clips(library_path: String, channels: Array) -> Dictionary:
    var library := load(library_path) as AnimationLibrary
    var clips := {}
    if library == null:
        push_error("scan: cannot load " + library_path)
        return clips
    for name in library.get_animation_list():
        var animation := library.get_animation(name)
        var fps := float(animation.get_meta("source_fps", 0.0))
        var frames := int(animation.get_meta("source_frames", 1))
        var entry := {
            "fps": fps,
            "frames": frames,
            "length": animation.length,
            "loop": animation.loop_mode,
            "tracks": animation.get_track_count(),
            "source_animation": str(animation.get_meta("source_animation", "")),
            "source_state_next": int(animation.get_meta("source_state_next", -1)),
            "channels": {},
            "opacity": {},
        }
        for channel in channels:
            var part_track := animation.find_track(NodePath("Channels/channel_%s:active_part" % channel), Animation.TYPE_VALUE)
            if part_track < 0: continue
            var slots: Array[int] = []
            for frame in frames:
                var time := float(frame) / maxf(fps, 1.0)
                var part := str(animation.value_track_interpolate(part_track, time))
                slots.append(int(part.trim_prefix("part_")) if part.begins_with("part_") else -1)
            entry.channels[channel] = run_lengths(slots)
            var opacity_track := animation.find_track(NodePath("Channels/channel_%s:active_opacity" % channel), Animation.TYPE_VALUE)
            if opacity_track >= 0 and animation.track_get_key_count(opacity_track) > 0:
                var values: Array[int] = []
                for frame in frames:
                    values.append(int(animation.value_track_interpolate(opacity_track, float(frame) / maxf(fps, 1.0))))
                var distinct := {}
                for value in values: distinct[value] = true
                if distinct.size() > 1 or not distinct.has(255):
                    entry.opacity[channel] = run_lengths(values)
        clips[str(name)] = entry
    return clips

func run_lengths(values: Array[int]) -> Array:
    var out := []
    for value in values:
        if not out.is_empty() and out[-1][0] == value:
            out[-1][1] += 1
        else:
            out.append([value, 1])
    return out
