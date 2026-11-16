extends Node3D
## Native animation keys supply one current default, never source frame tables.

## Which part node this channel shows, and its source opacity (255 opaque). One
## pair of keys per channel replaces a visible and a transparency track for
## every part: Hype's library held 327,000 of those and took 1.9 s to load.
@export var active_part: StringName = &"":
    set(value):
        active_part = value
        _apply_active_part()
@export var active_opacity: int = 255:
    set(value):
        active_opacity = value
        _apply_active_part()

## Speech animation (0041e4c0, applied by GAM_PlayAnim 004330f0): while set,
## the channel shows this part instead of its keyed one, and an optional
## tweened alternate of the channel is hidden. The keyed part returns when the
## speech ends.
var speech_part: StringName = &"":
    set(value):
        if speech_part == value: return
        speech_part = value
        _apply_active_part()

func _apply_active_part() -> void:
    var wanted := speech_part if speech_part != &"" else active_part
    for child in get_children():
        if child.has_meta("tween_parts"):
            (child as Node3D).visible = speech_part == &""
            continue
        var name := str(child.name)
        if not (name.begins_with("part_") or name.begins_with("reset_part_")): continue
        var shown := child.name == wanted and active_opacity > 0
        child.visible = shown
        child.set("transparency", 1.0 - float(active_opacity) / 255.0 if shown else 0.0)
@export var sample_visibility: int = -1:
    set(value):
        sample_visibility = value
        if value < 0: return
        var channels := get_parent()
        var actor := channels.get_parent() if channels != null else null
        if actor == null:
            visible = value != 0
            return
        var component: Variant = actor.get("source_channel_visibility")
        if component == null:
            visible = value != 0
            return
        component.apply_sample(self, value)
