//! The Fix map-screen state as one native Resource shared by every level.
use super::{Project, disk_path, quoted};
use crate::model::{AssetPath, scene::MapState};
use anyhow::{Result, ensure};
use std::fmt::Write as _;

/// Writes the shared state and returns its `res://` path.
pub(super) fn export(project: &mut Project, value: &MapState) -> Result<String> {
    ensure!(
        value.objects.len() == 100,
        "map state must have a hundred objects"
    );
    let mut text = format!(
        "[gd_resource type=\"Resource\" load_steps={} format=3]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/ui/map_state.gd\" id=\"state\"]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/ui/map_object.gd\" id=\"object\"]\n",
        value.objects.len() + 3
    );
    for (index, object) in value.objects.iter().enumerate() {
        // 00401e00 ends every Fix load with 00416780, which leaves object 0
        // (the player's icon) with +0 = 0, enabled = 1 and +0x34 = 0.
        let (kind, enabled, word) = if index == 0 {
            (0, true, 0)
        } else {
            (object.kind, object.enabled != 0, object.epoque)
        };
        writeln!(
            text,
            "\n[sub_resource type=\"Resource\" id=\"object{index}\"]\nscript = ExtResource(\"object\")\nkind = {kind}\nlevel_name = {}\nposition = Vector2i({}, {})\nhas_icon = {}\nenabled = {enabled}\nepoque = {word}\nlabel = {}",
            quoted(&object.name),
            object.position[0],
            object.position[1],
            object.has_icon,
            quoted(&object.label)
        )?;
    }
    let objects = (0..value.objects.len())
        .map(|index| format!("SubResource(\"object{index}\")"))
        .collect::<Vec<_>>()
        .join(", ");
    // The same reset empties the ten destination slots and leaves only
    // epoque 0 active, whatever the snapshot held.
    writeln!(
        text,
        "\n[resource]\nscript = ExtResource(\"state\")\nobjects = Array[Resource]([{objects}])\ndestinations = PackedInt32Array({})\nepoques = PackedInt32Array(1, 0, 0, 0)",
        vec!["-2"; value.destinations.len()].join(", ")
    )?;
    let path = disk_path(
        &project.selection,
        &AssetPath::new("fix:/map/state")?,
        "tres",
    );
    project.write(path.clone(), text.as_bytes())?;
    Ok(format!("res://{path}"))
}
