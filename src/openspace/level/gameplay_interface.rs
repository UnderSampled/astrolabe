//! The level's GamePlay Interface list (GamInter.c), read from the snapshot.
//!
//! 00446850 reads twelve bytes of the level GPT into the list head at
//! 0x00745710: first interface, last interface, count. Every level GPT has
//! the same size and the triple sits at 0x3e18; the importer checks that the
//! chain it finds there has the stated count and tail. The records are the
//! allocations of 004458d0 (interface), 004455b0 (slide block), 00445760
//! (texture list), 00445730 (list cell), 00445620 (texture item) and 004456f0
//! (text item); their name fields are 200 bytes and the lookups 00445a00,
//! 004457e0, 00445880 and 00445830 walk them in list order.
use super::{container::u32_at, container::wire, records::*, session::SourceSession};
use crate::model::{
    AssetPath,
    gameplay_interface::{
        GameplayInterface, InterfaceSlide, InterfaceText, InterfaceTextureItem,
        InterfaceTextureList,
    },
};
use anyhow::{Context, Result, ensure};
use binrw::BinRead;

const LIST_HEAD: usize = 0x3e18;

#[derive(BinRead)]
#[br(little)]
struct InterfaceWire {
    name: [u8; 200],
    drawn: u8,
    drawn_padding: [u8; 3],
    _slide: u32,
    _first_list: u32,
    _last_list: u32,
    list_count: u32,
    _first_text: u32,
    _last_text: u32,
    text_count: u32,
    _next: u32,
    _previous: u32,
    _owner: u32,
}
impl InterfaceWire {
    const SIZE: usize = 0xf4;
    const SLIDE: usize = 0xcc;
    const FIRST_LIST: usize = 0xd0;
    const LAST_LIST: usize = 0xd4;
    const FIRST_TEXT: usize = 0xdc;
    const LAST_TEXT: usize = 0xe0;
    const NEXT: usize = 0xe8;
    const PREVIOUS: usize = 0xec;
}

#[derive(BinRead)]
#[br(little)]
struct SlideWire {
    offset: [f32; 2],
    target: [f32; 2],
    milliseconds: u32,
    busy: u8,
    busy_padding: [u8; 3],
}

#[derive(BinRead)]
#[br(little)]
struct TextureListWire {
    name: [u8; 200],
    visible: u8,
    visible_padding: [u8; 3],
    _current: u32,
    _first_cell: u32,
    _last_cell: u32,
    cell_count: u32,
    _next: u32,
    _previous: u32,
    _owner: u32,
}
impl TextureListWire {
    const SIZE: usize = 0xe8;
    const CURRENT: usize = 0xcc;
    const FIRST_CELL: usize = 0xd0;
    const NEXT: usize = 0xdc;
}

/// 00445730: item, next cell, previous cell, owning list head.
struct CellWire;
impl CellWire {
    const SIZE: usize = 0x10;
    const ITEM: usize = 0;
    const NEXT: usize = 4;
}

#[derive(BinRead)]
#[br(little)]
struct TextureItemWire {
    name: [u8; 200],
    _material: u32,
    top_left: [f32; 2],
    bottom_right: [f32; 2],
    uv_top_left: [f32; 2],
    uv_bottom_right: [f32; 2],
    rotation: f32,
}
impl TextureItemWire {
    const SIZE: usize = 0xf0;
    const MATERIAL: usize = 0xc8;
}

#[derive(BinRead)]
#[br(little)]
struct TextItemWire {
    name: [u8; 200],
    text: [u8; 64],
    center: [f32; 2],
    _next: u32,
    _previous: u32,
    _owner: u32,
}
impl TextItemWire {
    const SIZE: usize = 0x11c;
    const NEXT: usize = 0x110;
}

fn text(bytes: &[u8]) -> Result<(String, Vec<u8>)> {
    let end = bytes
        .iter()
        .position(|&b| b == 0)
        .context("gameplay interface text lacks terminator")?;
    Ok((
        super::dialogue::decode_cp1252(&bytes[..end])?,
        bytes[end + 1..].to_vec(),
    ))
}

fn record<'a>(s: &'a SourceSession, address: Address, size: usize, what: &str) -> Result<&'a [u8]> {
    let bytes = s.allocation_bytes(address)?;
    ensure!(
        bytes.len() == size,
        "{what} record size differs: {}",
        bytes.len()
    );
    Ok(bytes)
}

fn texture_item(s: &SourceSession, address: Address) -> Result<InterfaceTextureItem> {
    let value: TextureItemWire = wire(record(s, address, TextureItemWire::SIZE, "texture item")?)?;
    let (name, name_tail) = text(&value.name)?;
    let material = s
        .pointer(address, TextureItemWire::MATERIAL)?
        .with_context(|| format!("texture item {name} has no material"))?;
    let texture = s
        .pointer(material, VisualMaterialWire::TEXTURE)?
        .with_context(|| format!("texture item {name} material has no texture"))?;
    let visual: VisualMaterialWire = wire(s.bytes(material, 132)?)?;
    let info: TextureInfoWire = wire(s.bytes(texture, 188)?)?;
    ensure!(
        [info.stored_width, info.stored_height] == [info.logical_width, info.logical_height],
        "texture item {name} texture has distinct stored and logical sizes"
    );
    let texture_name = std::str::from_utf8(info.name.split(|b| *b == 0).next().unwrap())?
        .replace('\\', "/")
        .to_ascii_lowercase();
    Ok(InterfaceTextureItem {
        source: s.source_identity(address)?,
        name,
        name_tail,
        material: s.source_identity(material)?,
        material_flags: visual.flags,
        texture: AssetPath::new(format!("texture:/{texture_name}"))?,
        texture_size: [info.stored_width, info.stored_height],
        texture_flags: info.flags,
        top_left: value.top_left,
        bottom_right: value.bottom_right,
        uv_top_left: value.uv_top_left,
        uv_bottom_right: value.uv_bottom_right,
        rotation: value.rotation,
    })
}

fn texture_list(s: &SourceSession, address: Address) -> Result<InterfaceTextureList> {
    let value: TextureListWire = wire(record(s, address, TextureListWire::SIZE, "texture list")?)?;
    let (name, name_tail) = text(&value.name)?;
    ensure!(
        value.visible <= 1 && value.visible_padding == [0; 3],
        "texture list {name} flag byte differs"
    );
    let current = s.pointer(address, TextureListWire::CURRENT)?;
    let mut items = Vec::new();
    let mut current_index = None;
    let mut cell = s.pointer(address, TextureListWire::FIRST_CELL)?;
    while let Some(at) = cell {
        record(s, at, CellWire::SIZE, "texture list cell")?;
        let item = s
            .pointer(at, CellWire::ITEM)?
            .with_context(|| format!("texture list {name} cell has no item"))?;
        if Some(item) == current {
            current_index = Some(u32::try_from(items.len())?);
        }
        items.push(texture_item(s, item)?);
        ensure!(
            items.len() <= 256,
            "texture list {name} cell chain is unbounded"
        );
        cell = s.pointer(at, CellWire::NEXT)?;
    }
    ensure!(
        items.len() == value.cell_count as usize,
        "texture list {name} has {} items, its count says {}",
        items.len(),
        value.cell_count
    );
    ensure!(
        current.is_none() || current_index.is_some(),
        "texture list {name} current item is not in its chain"
    );
    Ok(InterfaceTextureList {
        source: s.source_identity(address)?,
        name,
        name_tail,
        visible: value.visible != 0,
        current: current_index,
        items,
    })
}

fn interface(s: &SourceSession, address: Address) -> Result<GameplayInterface> {
    let value: InterfaceWire = wire(record(s, address, InterfaceWire::SIZE, "interface")?)?;
    let (name, name_tail) = text(&value.name)?;
    ensure!(
        value.drawn <= 1 && value.drawn_padding == [0; 3],
        "interface {name} drawn byte differs"
    );
    let slide = match s.pointer(address, InterfaceWire::SLIDE)? {
        Some(at) => {
            let block: SlideWire = wire(record(s, at, 0x18, "slide block")?)?;
            ensure!(
                block.busy <= 1 && block.busy_padding == [0; 3],
                "interface {name} slide busy byte differs"
            );
            Some(InterfaceSlide {
                source: s.source_identity(at)?,
                offset: block.offset,
                target: block.target,
                milliseconds: block.milliseconds,
                busy: block.busy != 0,
            })
        }
        None => None,
    };
    let mut texture_lists = Vec::new();
    let mut list = s.pointer(address, InterfaceWire::FIRST_LIST)?;
    let mut last = None;
    while let Some(at) = list {
        texture_lists.push(texture_list(s, at).with_context(|| format!("interface {name}"))?);
        ensure!(
            texture_lists.len() <= 256,
            "interface {name} list chain is unbounded"
        );
        last = list;
        list = s.pointer(at, TextureListWire::NEXT)?;
    }
    ensure!(
        texture_lists.len() == value.list_count as usize
            && last == s.pointer(address, InterfaceWire::LAST_LIST)?,
        "interface {name} texture list chain differs from its tail and count"
    );
    let mut texts = Vec::new();
    let mut item = s.pointer(address, InterfaceWire::FIRST_TEXT)?;
    let mut last = None;
    while let Some(at) = item {
        let value: TextItemWire = wire(record(s, at, TextItemWire::SIZE, "text item")?)?;
        let (item_name, item_tail) = text(&value.name)?;
        let (content, text_tail) = text(&value.text)?;
        texts.push(InterfaceText {
            source: s.source_identity(at)?,
            name: item_name,
            name_tail: item_tail,
            text: content,
            text_tail,
            center: value.center,
        });
        ensure!(
            texts.len() <= 256,
            "interface {name} text chain is unbounded"
        );
        last = item;
        item = s.pointer(at, TextItemWire::NEXT)?;
    }
    ensure!(
        texts.len() == value.text_count as usize
            && last == s.pointer(address, InterfaceWire::LAST_TEXT)?,
        "interface {name} text chain differs from its tail and count"
    );
    Ok(GameplayInterface {
        source: s.source_identity(address)?,
        name,
        name_tail,
        drawn: value.drawn != 0,
        slide,
        texture_lists,
        texts,
    })
}

pub(super) fn import(s: &SourceSession) -> Result<Vec<GameplayInterface>> {
    let head = u32_at(&s.gpt, LIST_HEAD)?;
    let tail = u32_at(&s.gpt, LIST_HEAD + 4)?;
    let count = u32_at(&s.gpt, LIST_HEAD + 8)? as usize;
    if head == 0 {
        ensure!(
            tail == 0 && count == 0,
            "empty gameplay interface list has a tail or count"
        );
        return Ok(Vec::new());
    }
    let mut interfaces = Vec::new();
    let mut at = Some(s.root(LIST_HEAD)?);
    let mut previous = None;
    while let Some(address) = at {
        ensure!(
            s.pointer(address, InterfaceWire::PREVIOUS)? == previous,
            "gameplay interface chain is not doubly linked"
        );
        interfaces.push(interface(s, address)?);
        ensure!(
            interfaces.len() <= 256,
            "gameplay interface chain is unbounded"
        );
        previous = at;
        at = s.pointer(address, InterfaceWire::NEXT)?;
    }
    ensure!(
        interfaces.len() == count && previous == Some(s.root(LIST_HEAD + 4)?),
        "gameplay interface chain has {} records, the list head says {count}",
        interfaces.len()
    );
    crate::model::gameplay_interface::validate(&interfaces)?;
    Ok(interfaces)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires supplied English Hype files"]
    fn local_levels_hold_their_gameplay_interfaces() -> Result<()> {
        let game = std::env::var_os("ASTROLABE_GAME_DIR")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| "disc".into());
        let mut levels: Vec<String> = std::fs::read_dir(game.join("Gamedata/World/Levels"))?
            .filter_map(|entry| entry.ok())
            .filter(|entry| entry.path().is_dir())
            .map(|entry| entry.file_name().to_string_lossy().to_ascii_lowercase())
            .collect();
        levels.sort();
        let mut with_interfaces = Vec::new();
        for level in &levels {
            let selection = crate::model::Selection::hype(level, "en")?;
            let session = SourceSession::open(&game, &selection)?;
            let interfaces = import(&session).with_context(|| level.clone())?;
            if std::env::var_os("ASTROLABE_PRINT_GAMEPLAY_INTERFACES").is_some() {
                for interface in &interfaces {
                    eprintln!(
                        "{level}: {} drawn {} slide {:?}",
                        interface.name,
                        interface.drawn,
                        interface.slide.as_ref().map(|s| (
                            s.offset,
                            s.target,
                            s.milliseconds,
                            s.busy
                        ))
                    );
                    for list in &interface.texture_lists {
                        eprintln!(
                            "  list {} visible {} current {:?}",
                            list.name, list.visible, list.current
                        );
                        for item in &list.items {
                            eprintln!(
                                "    item {} {} {:?} xy {:?}-{:?} uv {:?}-{:?} angle {} flags {:#x} {:#x}",
                                item.name,
                                item.texture.as_str(),
                                item.texture_size,
                                item.top_left,
                                item.bottom_right,
                                item.uv_top_left,
                                item.uv_bottom_right,
                                item.rotation,
                                item.material_flags,
                                item.texture_flags
                            );
                        }
                    }
                    for text in &interface.texts {
                        eprintln!("  text {} {:?} at {:?}", text.name, text.text, text.center);
                    }
                }
            }
            if !interfaces.is_empty() {
                with_interfaces.push(level.clone());
            }
        }
        // The eight levels whose scripts call Proc_GPI are the ones with a list.
        assert_eq!(
            with_interfaces,
            [
                "brigand", "brigand3", "ciel1", "ciel2", "ciel3", "ciel4", "toras", "toras2"
            ]
        );
        Ok(())
    }
}
