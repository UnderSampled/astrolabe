//! The level's GamePlay Interfaces as one native, editable scene of Controls.
//!
//! Every interface is a Control; its texture lists are Controls whose images
//! are TextureRects (rectangle, texture region and flips are the source
//! rectangle and UV window), and its text items are Labels in the level's
//! Playmo_Font2_0 font. `ui/gameplay_interfaces.gd` implements the Proc_GPI
//! calls on that tree.
use super::{Project, disk_path, quoted};
use crate::model::{
    AssetPath, AssetRef,
    content::ContentSource,
    dialogue::DialoguePresentation,
    gameplay_interface::{GameplayInterface, InterfaceTextureItem},
    texture::Texture,
};
use anyhow::{Context, Result, ensure};
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt::Write as _,
};

/// 00446790 gives the interfaces' text handle this font.
const FONT: &str = "Playmo_Font2_0";
/// FON_fn_vDraw3DString projects font units at depth 0 with a half width of
/// 4.65 and a half height of 3.49 on 640 pixels.
const FONT_SCALE: f32 = 640.0 / (2.0 * 4.65);

fn image(
    project: &mut Project,
    source: &mut impl ContentSource,
    item: &InterfaceTextureItem,
) -> Result<String> {
    // 00499ed0: material bit 0 uses the texture; texture bit 1 is the colour
    // key, bit 3 alpha and bit 5 additive blending.
    ensure!(
        item.material_flags & 1 != 0 && item.texture_flags & 0x20 == 0,
        "gameplay interface image {} needs an untextured or additive material",
        item.name
    );
    let reference = AssetRef::<Texture>::from_path(item.texture.clone());
    let texture = source.load(&reference)?;
    project.retain_texture_mips(&reference, &texture)?;
    ensure!(
        [texture.width(), texture.height()] == item.texture_size,
        "gameplay interface texture {} changed from its source size",
        item.texture
    );
    let mut rgba = texture.rgba8(0)?;
    if item.texture_flags & 2 != 0 {
        rgba = super::material::keyed_rgba(&texture, &rgba);
    }
    let path = disk_path(&project.selection, &item.texture, "gpi.png");
    project.write(
        path.clone(),
        &super::material::png(texture.width(), texture.height(), &rgba)?,
    )?;
    Ok(format!("res://{path}"))
}

/// A node name Godot accepts, unique among its siblings.
fn node_name(name: &str, siblings: &mut BTreeSet<String>) -> String {
    let base: String = name
        .chars()
        .map(|c| {
            if matches!(c, '.' | ':' | '@' | '/' | '"' | '%') || c.is_control() {
                '_'
            } else {
                c
            }
        })
        .collect();
    let mut unique = base.clone();
    let mut suffix = 2;
    while !siblings.insert(unique.to_lowercase()) {
        unique = format!("{base}_{suffix}");
        suffix += 1;
    }
    unique
}

const FULL_RECT: &str =
    "layout_mode = 0\noffset_right = 640.0\noffset_bottom = 480.0\nmouse_filter = 2";

/// `name = value` lines for the properties that differ from their defaults,
/// as Godot itself saves a scene.
fn changed(properties: &[(&str, String, &str)]) -> String {
    properties
        .iter()
        .filter(|(_, value, default)| value != default)
        .map(|(name, value, _)| format!("{name} = {value}\n"))
        .collect()
}

/// Writes the level's interface scene and returns its `res://` path.
pub(super) fn export(
    project: &mut Project,
    source: &mut impl ContentSource,
    interfaces: &[GameplayInterface],
) -> Result<String> {
    crate::model::gameplay_interface::validate(interfaces)?;
    let has_text = interfaces
        .iter()
        .any(|interface| !interface.texts.is_empty());
    let mut resources = String::new();
    for (id, script) in [
        ("interfaces", "gameplay_interfaces"),
        ("interface", "gameplay_interface"),
        ("list", "gameplay_interface_list"),
        ("item", "gameplay_interface_item"),
        ("text", "gameplay_interface_text"),
        ("animations", "gameplay_interface_animations"),
    ] {
        writeln!(
            resources,
            "[ext_resource type=\"Script\" path=\"res://addons/astrolabe/ui/{script}.gd\" id=\"{id}\"]"
        )?;
    }
    let mut steps = 6;
    // The texts share the dialogue's font, glyph material and FON placement.
    let mut font_color = [1.0; 4];
    let mut presentation_property = String::new();
    if has_text {
        let style = AssetPath::new(format!(
            "level:/dialogue/presentation/{}",
            project.selection.locale
        ))?;
        let presentation = source
            .load(&AssetRef::<DialoguePresentation>::from_path(style.clone()))
            .context("gameplay interface text needs the level's dialogue font")?;
        ensure!(
            presentation.font_name == FONT,
            "gameplay interface text needs {FONT}, the level's dialogue font is {}",
            presentation.font_name
        );
        font_color = presentation.normal_color;
        writeln!(
            resources,
            "[ext_resource type=\"PackedScene\" path=\"res://addons/astrolabe/ui/dialogue_span_view.tscn\" id=\"span\"]\n[ext_resource type=\"Resource\" path={} id=\"presentation\"]\n[ext_resource type=\"FontFile\" path={} id=\"font\"]",
            quoted(&format!(
                "res://{}",
                disk_path(&project.selection, &style, "tres")
            )),
            quoted(&format!(
                "res://{}",
                disk_path(&project.selection, &style, "font.tres")
            ))
        )?;
        presentation_property = "presentation = ExtResource(\"presentation\")\n".into();
        steps += 3;
    }
    let mut images = BTreeMap::<AssetPath, usize>::new();
    let mut windows = String::new();
    let mut window_count = 0;
    let mut nodes = String::new();
    let mut interface_names = BTreeSet::from(["animations".to_owned()]);
    for interface in interfaces {
        let interface_node = node_name(&interface.name, &mut interface_names);
        let busy = interface.slide.as_ref().is_some_and(|slide| slide.busy);
        write!(
            nodes,
            "\n[node name={} type=\"Control\" parent=\".\"]\n{}{FULL_RECT}\nscript = ExtResource(\"interface\")\nsource_name = {}\n{}",
            quoted(&interface_node),
            changed(&[("visible", (interface.drawn && !busy).to_string(), "true")]),
            quoted(&interface.name),
            changed(&[("drawn", interface.drawn.to_string(), "false")])
        )?;
        if let Some(slide) = &interface.slide {
            write!(
                nodes,
                "slide_present = true\n{}",
                changed(&[
                    (
                        "slide_offset",
                        format!("Vector2({:?}, {:?})", slide.offset[0], slide.offset[1]),
                        "Vector2(0.0, 0.0)"
                    ),
                    (
                        "slide_target",
                        format!("Vector2({:?}, {:?})", slide.target[0], slide.target[1]),
                        "Vector2(0.0, 0.0)"
                    ),
                    ("slide_milliseconds", slide.milliseconds.to_string(), "0"),
                    ("slide_busy", slide.busy.to_string(), "false"),
                ])
            )?;
        }
        let mut child_names = BTreeSet::new();
        for list in &interface.texture_lists {
            let list_node = node_name(&list.name, &mut child_names);
            let mut item_names = BTreeSet::new();
            let item_nodes: Vec<String> = list
                .items
                .iter()
                .map(|item| node_name(&item.name, &mut item_names))
                .collect();
            write!(
                nodes,
                "\n[node name={} type=\"Control\" parent={}]\n{FULL_RECT}\nscript = ExtResource(\"list\")\nsource_name = {}\n{}",
                quoted(&list_node),
                quoted(&interface_node),
                quoted(&list.name),
                changed(&[("shown", list.visible.to_string(), "true")])
            )?;
            if let Some(current) = list.current {
                writeln!(
                    nodes,
                    "current = NodePath({})",
                    quoted(&item_nodes[current as usize])
                )?;
            }
            for (index, item) in list.items.iter().enumerate() {
                let [left, top] = item.top_left;
                let [right, bottom] = item.bottom_right;
                let [u0, v0] = item.uv_top_left;
                let [u1, v1] = item.uv_bottom_right;
                ensure!(
                    right >= left && bottom >= top,
                    "gameplay interface image {} has a reversed rectangle",
                    item.name
                );
                ensure!(
                    [u0, v0, u1, v1].iter().all(|v| (0.0..=1.0).contains(v)),
                    "gameplay interface image {} has a UV window outside its texture",
                    item.name
                );
                let image_id = match images.get(&item.texture) {
                    Some(id) => *id,
                    None => {
                        let id = images.len();
                        writeln!(
                            resources,
                            "[ext_resource type=\"Texture2D\" path={} id=\"image{id}\"]",
                            quoted(&image(project, source, item)?)
                        )?;
                        images.insert(item.texture.clone(), id);
                        steps += 1;
                        id
                    }
                };
                // The whole image needs no region; a reversed window is the
                // same region with a flip.
                let whole = u0.min(u1) == 0.0
                    && u0.max(u1) == 1.0
                    && v0.min(v1) == 0.0
                    && v0.max(v1) == 1.0;
                let texture = if whole {
                    format!("ExtResource(\"image{image_id}\")")
                } else {
                    let [width, height] = item.texture_size.map(|side| side as f32);
                    writeln!(
                        windows,
                        "\n[sub_resource type=\"AtlasTexture\" id=\"window{window_count}\"]\natlas = ExtResource(\"image{image_id}\")\nregion = Rect2({:?}, {:?}, {:?}, {:?})",
                        u0.min(u1) * width,
                        v0.min(v1) * height,
                        (u1 - u0).abs() * width,
                        (v1 - v0).abs() * height
                    )?;
                    window_count += 1;
                    steps += 1;
                    format!("SubResource(\"window{}\")", window_count - 1)
                };
                let flip_v = v0 > v1;
                let turned = item.rotation != 0.0;
                write!(
                    nodes,
                    "\n[node name={} type=\"TextureRect\" parent={}]\n{}layout_mode = 0\n{}pivot_offset = Vector2({:?}, {:?})\nmouse_filter = 2\ntexture_filter = 2\ntexture = {texture}\nexpand_mode = 1\nstretch_mode = 0\n{}script = ExtResource(\"item\")\nsource_name = {}\n{}",
                    quoted(&item_nodes[index]),
                    quoted(&format!("{interface_node}/{list_node}")),
                    changed(&[(
                        "visible",
                        (list.visible && list.current == Some(index as u32)).to_string(),
                        "true"
                    )]),
                    changed(&[
                        ("offset_left", format!("{left:?}"), "0.0"),
                        ("offset_top", format!("{top:?}"), "0.0"),
                        ("offset_right", format!("{right:?}"), "0.0"),
                        ("offset_bottom", format!("{bottom:?}"), "0.0"),
                        ("rotation", format!("{:?}", item.rotation), "0.0"),
                    ]),
                    (right - left) * 0.5,
                    (bottom - top) * 0.5,
                    changed(&[
                        ("flip_h", (u0 > u1).to_string(), "false"),
                        // 0047abb0 mirrors a turned quad top to bottom.
                        ("flip_v", (flip_v != turned).to_string(), "false"),
                    ]),
                    quoted(&item.name),
                    changed(&[
                        ("source_flip_v", flip_v.to_string(), "false"),
                        ("source_rotation", format!("{:?}", item.rotation), "0.0"),
                    ])
                )?;
            }
        }
        for text in &interface.texts {
            // Where the centre projects; the script centres the string on it.
            let x = (text.center[0] * (9.0 / 640.0) - 4.5 + 4.65) * FONT_SCALE;
            let y = (3.49 - (3.375 - text.center[1] * (9.0 / 640.0))) * FONT_SCALE;
            writeln!(
                nodes,
                "\n[node name={} parent={} instance=ExtResource(\"span\")]\noffset_left = {x:?}\noffset_top = {y:?}\ntheme_override_fonts/font = ExtResource(\"font\")\ntheme_override_colors/font_color = Color({:?}, {:?}, {:?}, {:?})\ntext = {}\nscript = ExtResource(\"text\")\nsource_name = {}\ncenter = Vector2({:?}, {:?})",
                quoted(&node_name(&text.name, &mut child_names)),
                quoted(&interface_node),
                font_color[0],
                font_color[1],
                font_color[2],
                font_color[3],
                quoted(&text.text),
                quoted(&text.name),
                text.center[0],
                text.center[1]
            )?;
        }
    }
    let scene = format!(
        "[gd_scene load_steps={} format=3]\n\n{resources}{windows}\n[node name=\"GameplayInterfaces\" type=\"Control\"]\n{FULL_RECT}\nscript = ExtResource(\"interfaces\")\n{presentation_property}{nodes}\n[node name=\"Animations\" type=\"Control\" parent=\".\"]\nvisible = false\nz_index = 1\n{FULL_RECT}\ntexture_filter = 2\nscript = ExtResource(\"animations\")\n",
        steps + 1
    );
    let path = disk_path(
        &project.selection,
        &AssetPath::new("level:/ui/gameplay_interfaces")?,
        "tscn",
    );
    project.write(path.clone(), scene.as_bytes())?;
    Ok(format!("res://{path}"))
}
