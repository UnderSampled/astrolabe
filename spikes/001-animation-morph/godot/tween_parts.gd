@tool
extends Node3D
## Selector of the tween alternate, one per channel: shows exactly one of its
## child meshes, the transition mesh of the frame the clip is on.
##
## It is the tween alternate's counterpart of `channel.gd`'s `active_part`: a
## clip keys one native property per channel instead of one visibility track
## per transition mesh, and a clip that selects nothing leaves every child
## hidden. Source opacity (255 opaque) is applied to the shown child with the
## same rule `channel.gd` uses for a classic part.
##
## Spike-owned presentation helper. In a production integration it would sit
## beside `channel.gd` in the support package.
@export var shown: StringName = &"":
    set(value):
        shown = value
        _apply()
@export var opacity: int = 255:
    set(value):
        opacity = value
        _apply()

func _apply() -> void:
    for child in get_children():
        var geometry := child as GeometryInstance3D
        if geometry == null: continue
        var visible_now := child.name == shown and opacity > 0
        geometry.visible = visible_now
        geometry.transparency = 1.0 - float(opacity) / 255.0 if visible_now else 0.0
