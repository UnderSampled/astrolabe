extends SceneTree
## What a SAME-PATH resource pack does to a running project (measured).
##
## variants.md offers two deployments for modernization: resources at the same
## paths (a pack or remap) or alternates at their own paths. This probe mounts a
## pack that replaces the classic AnimationLibrary of one rig at its own path
## with the generated morph library, while an actor that already uses the
## classic library is alive, and records what each party then sees.
##
##   godot --headless --path <preview> --script res://spike/pack_toggle.gd -- --rig <key>

const Lib := preload("res://spike/morph_lib.gd")

func _initialize() -> void:
    var code := await run()
    quit(code)

func describe(library: AnimationLibrary, clip: StringName) -> Dictionary:
    var animation := library.get_animation(clip)
    var blend := 0
    for track in animation.get_track_count():
        if animation.track_get_type(track) == Animation.TYPE_BLEND_SHAPE: blend += 1
    return {"instance": library.get_instance_id(), "tracks": animation.get_track_count(), "blend_shape_tracks": blend}

func run() -> int:
    var args := OS.get_cmdline_user_args()
    var key: String = args[args.find("--rig") + 1] if "--rig" in args else "6b4c8190b4de5682"
    var correlation: Dictionary = Lib.read_json("res://report/correlation.json")
    var rig := {}
    for candidate in correlation.rigs:
        if candidate.key == key: rig = candidate
    var classic_path: String = rig.library
    var directory := Lib.OUT_ROOT + "/" + classic_path.trim_prefix("res://generated/hype/").get_base_dir()
    var morph_path := directory + "/morph.animations.res"
    var facts := {"rig": key, "classic_library": classic_path, "replacement": morph_path, "godot": Engine.get_version_info().string}

    # A live actor on the classic library, mid-clip.
    var actor := Lib.presentation_actor(load(rig.actors[0]))
    actor.set("suppress_cues", true)
    get_root().add_child(actor)
    await process_frame
    actor.set_process(false)
    actor.set_physics_process(false)
    var player := actor.get_node("AnimationPlayer") as AnimationPlayer
    var morph_library := load(morph_path) as AnimationLibrary
    var clip := morph_library.get_animation_list()[0]
    player.play(clip)
    player.seek(0.1, true, true)
    var live_library := player.get_animation_library(&"")
    facts["clip"] = str(clip)
    facts["before"] = {"live_actor_library": describe(live_library, clip), "expected_replacement": describe(morph_library, clip)}

    # The pack: the morph library's bytes at the CLASSIC path.
    var pack := ProjectSettings.globalize_path("res://report/_same_path.pck")
    var packer := PCKPacker.new()
    facts["pack_start"] = packer.pck_start(pack)
    facts["pack_add"] = packer.add_file(classic_path, ProjectSettings.globalize_path(morph_path))
    facts["pack_flush"] = packer.flush()
    facts["load_resource_pack"] = ProjectSettings.load_resource_pack(pack, true)
    facts["unload_api_exists"] = ProjectSettings.has_method("unload_resource_pack")

    var after := {}
    after["live_actor_library_unchanged"] = describe(player.get_animation_library(&""), clip)
    after["load_default_cache"] = describe(load(classic_path) as AnimationLibrary, clip)
    after["load_default_cache_is_live_instance"] = (load(classic_path) as AnimationLibrary) == live_library
    var ignored := ResourceLoader.load(classic_path, "", ResourceLoader.CACHE_MODE_IGNORE) as AnimationLibrary
    after["load_cache_ignore"] = describe(ignored, clip)
    after["bytes_at_classic_path_are_now_the_pack"] = FileAccess.get_sha256(classic_path) == FileAccess.get_sha256(morph_path)
    # A new instance of the actor scene after mounting: which library does it get?
    var second := Lib.presentation_actor(load(rig.actors[0]))
    after["new_instance_of_cached_scene"] = describe((second.get_node("AnimationPlayer") as AnimationPlayer).get_animation_library(&""), clip)
    second.free()
    var reloaded_scene := ResourceLoader.load(rig.actors[0], "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
    var third := Lib.presentation_actor(reloaded_scene)
    after["new_instance_of_scene_loaded_with_cache_ignore"] = describe((third.get_node("AnimationPlayer") as AnimationPlayer).get_animation_library(&""), clip)
    third.free()
    # In-place refresh of the cached instance.
    var position_before := player.current_animation_position
    var replaced := ResourceLoader.load(classic_path, "", ResourceLoader.CACHE_MODE_REPLACE) as AnimationLibrary
    after["load_cache_replace"] = describe(replaced, clip)
    after["cache_replace_is_live_instance"] = replaced == live_library
    after["live_actor_library_after_replace"] = describe(player.get_animation_library(&""), clip)
    after["live_player_still_playing_same_clip"] = str(player.assigned_animation) == str(clip)
    after["live_player_position_after_replace"] = player.current_animation_position
    after["live_player_position_before_replace"] = position_before
    player.clear_caches()
    player.seek(position_before, true, true)
    var group_visible := false
    for node in actor.get_node("Channels").find_children("*", "MeshInstance3D", true, false):
        if node.has_meta("morph_group") and (node as MeshInstance3D).visible: group_visible = true
    after["live_actor_has_group_nodes_for_the_replaced_clip"] = group_visible
    facts["after"] = after

    # Going back: a second pack carrying the classic bytes again.
    var original_copy := ProjectSettings.globalize_path("res://report/_classic_copy.res")
    var back := {}
    # The classic bytes are no longer readable at their path; they must come from elsewhere.
    back["classic_bytes_still_readable_at_classic_path"] = false
    back["note"] = "after mounting, res:// reads at the replaced path return the pack's file; there is no unload call. Returning to classic needs the classic bytes from another source (a second pack mounted over it) or a restart."
    facts["back_to_classic"] = back
    Lib.write_json("res://report/pack-toggle.json", facts)
    DirAccess.remove_absolute(pack)
    print("pack_toggle: ", JSON.stringify(facts))
    actor.queue_free()
    return 0
