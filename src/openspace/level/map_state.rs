//! Map-screen state from the finite Fix loader path: the hundred map objects,
//! the ten destination slots and the four epoque words.
use super::{
    container::{file, pointer_file, u32_at, wire},
    records::*,
    session::SourceSession,
};
use crate::model::scene::{MapObject, MapState};
use anyhow::{Context, Result, ensure};
use binrw::BinRead;
use std::path::Path;

/// 00401e00 reads the Fix global pointers in a fixed order. The multilingual
/// inventory list root is the word at 18124; 0041c290 then reads eighteen
/// pointers (18128..18200) and 00416420 follows: four epoque icon materials,
/// the hundred map objects, the destination words, the epoque words, five
/// more materials and the sound-effect handle.
const EPOQUE_ICONS: usize = 18200;
const OBJECTS: usize = EPOQUE_ICONS + 4 * 4;
const DESTINATIONS: usize = OBJECTS + 100 * 4;
const EPOQUES: usize = DESTINATIONS + 4;

/// 00416800 allocates 0x48 bytes per object. 00416560 names the authored
/// fields (its `setting` line is `%d %s %d %d %s %d %d %s`, the fifth being the
/// icon texture bound at +0x18); 00416260 stores the enabled word at +0x30.
#[derive(BinRead)]
#[br(little)]
struct ObjectWire {
    kind: i32,
    name: [u8; 12],
    position: [i32; 2],
    icon: u32,
    unknown: [u8; 20],
    enabled: u32,
    epoque: i32,
    label: [u8; 16],
}

fn text(bytes: &[u8]) -> Result<(String, Vec<u8>)> {
    let end = bytes
        .iter()
        .position(|&b| b == 0)
        .context("map object text lacks terminator")?;
    Ok((
        super::dialogue::decode_cp1252(&bytes[..end])?,
        bytes[end + 1..].to_vec(),
    ))
}

pub(super) fn import(s: &SourceSession, game: &Path) -> Result<MapState> {
    let source = game.join("Gamedata/World/Levels");
    let gpt = file(&source.join("Fix.gpt"))?;
    let rtp = pointer_file(&file(&source.join("Fix.rtp"))?)?;
    let root = |slot: usize| -> Result<Address> {
        let word = u32_at(&gpt, slot)?;
        s.resolve_local(
            Owner::Fix,
            *rtp.get(&word).context("map state root lacks RTP")?,
            word,
        )
    };
    let mut objects = Vec::with_capacity(100);
    for index in 0..100 {
        let address = root(OBJECTS + index * 4).with_context(|| format!("map object {index}"))?;
        let bytes = s.allocation_bytes(address)?;
        ensure!(
            bytes.len() == 0x48,
            "map object {index} record size differs: {}",
            bytes.len()
        );
        let value: ObjectWire = wire(bytes)?;
        let (name, name_tail) = text(&value.name)?;
        let (label, label_tail) = text(&value.label)?;
        objects.push(MapObject {
            source: s.source_identity(address)?,
            kind: value.kind,
            name,
            name_tail,
            position: value.position,
            has_icon: value.icon != 0,
            unknown: value.unknown.to_vec(),
            enabled: value.enabled,
            epoque: value.epoque,
            label,
            label_tail,
        });
    }
    let words = |slot: usize, count: usize| -> Result<Vec<u32>> {
        let bytes = s.allocation_bytes(root(slot)?)?;
        ensure!(
            bytes.len() == count * 4,
            "map state word table size differs: {}",
            bytes.len()
        );
        (0..count).map(|index| u32_at(bytes, index * 4)).collect()
    };
    Ok(MapState {
        objects,
        destinations: words(DESTINATIONS, 10)
            .context("map destination words")?
            .into_iter()
            .map(|word| word as i32)
            .collect(),
        epoques: words(EPOQUES, 4).context("map epoque words")?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    #[ignore = "requires supplied English Hype files"]
    fn local_map_state_follows_fix_loader_order() -> Result<()> {
        let game = std::env::var_os("ASTROLABE_GAME_DIR")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| "disc".into());
        let selection = crate::model::Selection::hype("manoir", "en")?;
        let session = SourceSession::open(&game, &selection)?;
        let state = import(&session, &game)?;
        if std::env::var_os("ASTROLABE_PRINT_MAP_STATE").is_some() {
            for (index, object) in state.objects.iter().enumerate() {
                eprintln!(
                    "{index} kind {} name {:?} at {:?} icon {} enabled {} epoque {} label {:?} unknown {:?}",
                    object.kind,
                    object.name,
                    object.position,
                    object.has_icon,
                    object.enabled,
                    object.epoque,
                    object.label,
                    object.unknown
                );
            }
            eprintln!(
                "destinations {:?} epoques {:?}",
                state.destinations, state.epoques
            );
        }
        assert_eq!(state.objects.len(), 100);
        // Authored objects 1..=91 carry their own table index; the rest are blank.
        for (index, object) in state.objects.iter().enumerate() {
            if (1..=91).contains(&index) {
                assert_eq!(object.kind, index as i32);
                assert!(!object.name.is_empty());
            } else {
                assert!(object.kind == 0 && object.name.is_empty());
            }
            assert!(object.enabled <= 1 && (0..4).contains(&object.epoque));
            assert!(object.unknown.iter().all(|&byte| byte == 0));
        }
        assert_eq!(state.objects[19].name, "toras");
        assert_eq!(
            (state.objects[20].name.as_str(), state.objects[20].epoque),
            ("toras2", 1)
        );
        assert_eq!(state.objects[1].label, "sctforet01");
        assert!(state.objects[0].has_icon && state.objects[51].has_icon);
        // The snapshot already holds what 00416780 writes after every Fix load.
        assert_eq!(state.destinations, vec![-2; 10]);
        assert_eq!(state.epoques, vec![1, 0, 0, 0]);
        Ok(())
    }
}
