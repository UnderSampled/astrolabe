//! A level's GamePlay Interfaces (GamInter.c): named 2D overlays that the
//! level's scripts draw, slide and animate through the Proc_GPI calls.
//!
//! One interface holds texture lists and text items. A texture list shows one
//! of its items at a time; an item is a material drawn in a 640x480 screen
//! rectangle with its own UV window. The lists and their order are the source
//! lookup order (names compare without case, first match wins).
use super::{AssetPath, ai::SourceObjectIdentity};
use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct GameplayInterface {
    pub source: SourceObjectIdentity,
    pub name: String,
    /// Name buffer bytes after the terminator (200-byte field).
    pub name_tail: Vec<u8>,
    /// +0xc8: the per-frame draw (004469d0) shows the interface while set.
    pub drawn: bool,
    pub slide: Option<InterfaceSlide>,
    pub texture_lists: Vec<InterfaceTextureList>,
    pub texts: Vec<InterfaceText>,
}

/// The 0x18-byte block at interface +0xcc. Proc_GPI_SlideGamePlayInterface
/// (00446b80) moves every current item from `offset` to `target` (both added
/// to its rectangle's top-left) in `milliseconds`, then swaps the two pairs.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InterfaceSlide {
    pub source: SourceObjectIdentity,
    pub offset: [f32; 2],
    pub target: [f32; 2],
    pub milliseconds: u32,
    /// +0x14: a slide is running; further slide requests are ignored.
    pub busy: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InterfaceTextureList {
    pub source: SourceObjectIdentity,
    pub name: String,
    pub name_tail: Vec<u8>,
    /// +0xc8: cleared while an animation draws in the list's place.
    pub visible: bool,
    /// Index into `items` of the item the list draws, if any.
    pub current: Option<u32>,
    pub items: Vec<InterfaceTextureItem>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InterfaceTextureItem {
    pub source: SourceObjectIdentity,
    pub name: String,
    pub name_tail: Vec<u8>,
    /// GLI material at +0xc8 and the texture it draws.
    pub material: SourceObjectIdentity,
    /// Material flags: bit 0 uses the texture, 0x20000200 blends (00499ed0).
    pub material_flags: u32,
    pub texture: AssetPath,
    pub texture_size: [u32; 2],
    /// Texture flags: bit 1 colour key, bit 3 alpha, bit 5 additive.
    pub texture_flags: u32,
    /// Screen rectangle in 640x480 units, y down.
    pub top_left: [f32; 2],
    pub bottom_right: [f32; 2],
    /// UV window with the image's top-left as origin (the draw passes 1 - v).
    pub uv_top_left: [f32; 2],
    pub uv_bottom_right: [f32; 2],
    /// +0xec: the angle Proc_GPI_Rotation leaves, in radians.
    pub rotation: f32,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InterfaceText {
    pub source: SourceObjectIdentity,
    pub name: String,
    pub name_tail: Vec<u8>,
    /// The 64-byte buffer at +0xc8 that SetText and SetTextNumber overwrite.
    pub text: String,
    pub text_tail: Vec<u8>,
    /// Centre in 640x480 units, y down.
    pub center: [f32; 2],
}

pub fn validate(interfaces: &[GameplayInterface]) -> Result<()> {
    for interface in interfaces {
        ensure!(
            !interface.name.is_empty()
                && interface.name.chars().count() + interface.name_tail.len() == 199,
            "gameplay interface name field differs"
        );
        if let Some(slide) = &interface.slide {
            ensure!(
                slide
                    .offset
                    .iter()
                    .chain(&slide.target)
                    .all(|v| v.is_finite()),
                "gameplay interface {} slide is not finite",
                interface.name
            );
        }
        for list in &interface.texture_lists {
            ensure!(
                !list.name.is_empty() && list.name.chars().count() + list.name_tail.len() == 199,
                "gameplay interface {} texture list name field differs",
                interface.name
            );
            ensure!(
                list.current
                    .is_none_or(|index| (index as usize) < list.items.len()),
                "gameplay interface {} list {} current item is not one of its items",
                interface.name,
                list.name
            );
            for item in &list.items {
                ensure!(
                    !item.name.is_empty()
                        && item.name.chars().count() + item.name_tail.len() == 199,
                    "gameplay interface {} item name field differs",
                    interface.name
                );
                ensure!(
                    item.top_left
                        .iter()
                        .chain(&item.bottom_right)
                        .chain(&item.uv_top_left)
                        .chain(&item.uv_bottom_right)
                        .chain([&item.rotation])
                        .all(|v| v.is_finite())
                        && item.texture_size.iter().all(|&side| side > 0),
                    "gameplay interface {} item {} geometry is invalid",
                    interface.name,
                    item.name
                );
            }
        }
        for text in &interface.texts {
            ensure!(
                !text.name.is_empty()
                    && text.name.chars().count() + text.name_tail.len() == 199
                    && text.text.chars().count() + text.text_tail.len() == 63
                    && text.center.iter().all(|v| v.is_finite()),
                "gameplay interface {} text item {} differs",
                interface.name,
                text.name
            );
        }
    }
    Ok(())
}
