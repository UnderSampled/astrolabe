//! Ordered scene ownership, distinct from reusable geometry and instance lighting.
use super::{
    AssetPath, AssetRef,
    geometry::{ModelInstance, SourceTransform},
    io::Content,
};
use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Scene {
    pub path: AssetPath,
    pub name: String,
    /// Explicit actor role, independent of a perso's display name or tree order.
    pub main_actor: Option<AssetRef<super::character::Perso>>,
    /// Shared Fix-owned armor definitions bound to this active level session.
    #[serde(default)]
    pub armor: Option<AssetRef<super::armor::ArmorCatalog>>,
    /// Shared Fix catalogue and admission state for this active level.
    #[serde(default)]
    pub inventory: Option<AssetRef<super::inventory_gameplay::InventoryCatalog>>,
    /// Localized Fix map labels and their initial activation, bound to this session.
    #[serde(default)]
    pub map_names: Option<Vec<MapName>>,
    /// Fix map-screen state the AI writes: object flags, destinations, epoques.
    #[serde(default)]
    pub map_state: Option<MapState>,
    /// The level's GamePlay Interfaces, in the list order the name lookups walk.
    #[serde(default)]
    pub gameplay_interfaces: Vec<super::gameplay_interface::GameplayInterface>,
    /// Source-derived Fix HUD projected into this level's saved screen scene.
    #[serde(default)]
    pub hud: Option<AssetRef<super::hud::HudPresentation>>,
    /// This level's source loading vignette, shown before its scene is loaded.
    #[serde(default)]
    pub loading: Option<super::loading::LoadingVignette>,
    /// Shared source actors referenced by AI but not rooted in this level's scene tree.
    /// These are useful assets with source identity, not fabricated scene nodes.
    #[serde(default)]
    pub global_actors: Vec<GlobalActor>,
    /// The level's always-active characters (GPT+0x2aec list, loader keyword
    /// CharacterIsAlwaysActive). The engine turn (0x44a1e0) runs them wherever
    /// they are; other characters run while their sector is the main actor's
    /// or in its activity list (00449cd0, 00449c60).
    #[serde(default)]
    pub always_active: Vec<AssetRef<super::character::Perso>>,
    /// Parents precede their children. IDs are stable within this asset.
    pub nodes: Vec<SceneNode>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MapName {
    pub source: super::ai::SourceObjectIdentity,
    pub label: String,
    pub position: [i32; 2],
    pub id: i32,
    pub unknown: i32,
    pub active: bool,
    /// Source label buffer bytes following the terminator, preserved explicitly.
    pub label_tail: Vec<u8>,
}

/// One of the hundred Fix map objects (0x48-byte records behind the pointer
/// table at 0x00750900). 00416560 names the authored fields; 00416260 writes
/// `enabled` for Map_vEnableObject.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MapObject {
    pub source: super::ai::SourceObjectIdentity,
    /// +0x00, the first number of the authored line.
    pub kind: i32,
    /// +0x04, twelve bytes.
    pub name: String,
    pub name_tail: Vec<u8>,
    /// +0x10 and +0x14.
    pub position: [i32; 2],
    /// Whether +0x18 holds an icon material.
    pub has_icon: bool,
    /// +0x1c..+0x30, not interpreted.
    pub unknown: Vec<u8>,
    /// +0x30, the word Map_vEnableObject stores (0 or 1).
    pub enabled: u32,
    /// +0x34, the seventh authored field: the epoque number (0..3) of the
    /// object's level.
    pub epoque: i32,
    /// +0x38, sixteen bytes.
    pub label: String,
    pub label_tail: Vec<u8>,
}

/// The map-screen state shared by every level (Fix memory, saved with the
/// game: 004164d0 registers the object flags, destinations and epoque words).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MapState {
    /// Always a hundred, in table order; the id an AI call passes is the index.
    pub objects: Vec<MapObject>,
    /// Ten slots holding a map-object id, or -2 when empty.
    pub destinations: Vec<i32>,
    /// Four words indexed by epoque number.
    pub epoques: Vec<u32>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct GlobalActor {
    pub source: super::ai::SourceObjectIdentity,
    pub perso: AssetRef<super::character::Perso>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SceneNode {
    pub properties: SceneNodeProperties,
    pub id: String,
    pub name: String,
    pub parent: Option<String>,
    pub kind: NodeKind,
    pub transform: Option<SourceTransform>,
    /// The instance holds geometry selection and radiosity; this node owns placement.
    pub instance: Option<AssetRef<ModelInstance>>,
    pub perso: Option<AssetRef<super::character::Perso>>,
    pub collision: Option<AssetRef<super::collision::Collision>>,
    pub draw_mask: u32,
    pub sector: Option<Sector>,
    pub light: Option<AssetRef<super::light::Light>>,
}

/// Node-owned state, independent of its reusable geometry and its data component.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SceneNodeProperties {
    /// Scene-local actor sector state; absent means no source holder was bound.
    /// This is independent of the sector's ordered character list.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub actor_sector: Option<ActorSectorMembership>,
    /// Preserve Hype's two IPO kind identities without splitting useful objects.
    pub source_kind: Option<u32>,
    /// Source VisualSet LOD count for physical visuals. Camera sector
    /// membership queries must use the same geometry selected by the source;
    /// an imported LOD-0 mesh is only equivalent when this is exactly one.
    #[serde(default)]
    pub source_visual_lod_count: Option<u16>,
    pub transform_space: TransformSpace,
    pub initial_global_transform: Option<SourceTransform>,
    /// Bounds used for source visibility/picking; these are not collision bodies.
    pub bounding_geometry: Option<AssetRef<super::collision::Collision>>,
    /// Hype's source opacity scale: 255 is fully opaque, zero is transparent.
    pub opacity: f32,
}

impl Scene {
    /// Resolve placement using useful values only, including source static/world
    /// transforms. Runtime cache counters and source virtual memory are irrelevant.
    pub fn global_transforms(&self) -> Result<std::collections::BTreeMap<String, SourceTransform>> {
        self.validate()?;
        fn multiply(a: &[[f32; 3]; 3], b: &[[f32; 3]; 3]) -> [[f32; 3]; 3] {
            std::array::from_fn(|c| {
                std::array::from_fn(|r| (0..3).map(|k| a[k][r] * b[c][k]).sum())
            })
        }
        let mut values: std::collections::BTreeMap<String, SourceTransform> = Default::default();
        for node in &self.nodes {
            let mut t = node.transform.clone().unwrap_or_default();
            if node.properties.transform_space == TransformSpace::Local
                && let Some(parent) = &node.parent
            {
                let p = &values[parent];
                t = SourceTransform {
                    translation: std::array::from_fn(|r| {
                        p.translation[r]
                            + (0..3)
                                .map(|k| p.basis[k][r] * t.translation[k])
                                .sum::<f32>()
                    }),
                    rotation: multiply(&p.rotation, &t.rotation),
                    basis: multiply(&p.basis, &t.basis),
                };
            }
            ensure!(
                t.translation
                    .iter()
                    .chain(t.rotation.iter().flatten())
                    .chain(t.basis.iter().flatten())
                    .all(|v| v.is_finite()),
                "scene global transform overflow"
            );
            values.insert(node.id.clone(), t);
        }
        Ok(values)
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TransformSpace {
    Local,
    World,
}
impl Default for SceneNodeProperties {
    fn default() -> Self {
        Self {
            actor_sector: None,
            source_kind: None,
            source_visual_lod_count: None,
            transform_space: TransformSpace::Local,
            initial_global_transform: None,
            bounding_geometry: None,
            opacity: 255.,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ActorSectorMembership {
    /// Perso+0x28 holder+4, as a named sector component in this scene.
    /// None is a known null current-sector identity.
    pub current: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum NodeKind {
    World,
    Sector,
    Object,
    Perso,
    Unknown(u32),
}

impl Content for Scene {
    const KIND: &'static str = "scene";
    fn identity(&self) -> Option<&AssetPath> {
        Some(&self.path)
    }
    fn validate(&self) -> Result<()> {
        if let Some(loading) = &self.loading {
            loading.validate()?;
        }
        super::gameplay_interface::validate(&self.gameplay_interfaces)?;
        if let Some(state) = &self.map_state {
            ensure!(
                state.objects.len() == 100
                    && state.destinations.len() == 10
                    && state.epoques.len() == 4,
                "map state tables must have 100 objects, 10 destinations and 4 epoques"
            );
            for object in &state.objects {
                ensure!(
                    object.source.role == super::ai::SourceRole::Fix,
                    "map object is not Fix-owned"
                );
                ensure!(
                    object.name.chars().count() + 1 + object.name_tail.len() == 12
                        && object.label.chars().count() + 1 + object.label_tail.len() == 16
                        && object.unknown.len() == 20,
                    "map object record fields differ in size"
                );
            }
        }
        if let Some(names) = &self.map_names {
            ensure!(
                names.len() == 60,
                "map name table must have 60 ordered entries"
            );
            for name in names {
                ensure!(
                    name.source.role == super::ai::SourceRole::Fix,
                    "map name is not Fix-owned"
                );
                ensure!(
                    !name.label.contains('\0')
                        && name.label.chars().count() + 1 + name.label_tail.len() == 40,
                    "map name label buffer differs"
                );
            }
        }
        if let Some(inventory) = &self.inventory {
            ensure!(
                inventory.path.as_str() == "fix:/inventory/gameplay",
                "scene inventory reference differs"
            );
        }
        if let Some(armor) = &self.armor {
            ensure!(
                armor.path.role() == super::PackageRole::Fix && armor.path.member().is_none(),
                "scene armor reference must identify a whole Fix asset"
            );
        }
        if let Some(hud) = &self.hud {
            ensure!(
                hud.path.role() == super::PackageRole::Fix && hud.path.member().is_none(),
                "scene HUD reference must identify a whole Fix asset"
            );
        }
        if let Some(actor) = &self.main_actor {
            ensure!(
                self.nodes
                    .iter()
                    .filter(|n| n.perso.as_ref() == Some(actor))
                    .count()
                    == 1,
                "main actor must resolve to one scene perso"
            );
        }
        let mut global_sources = Vec::new();
        let mut global_persos = BTreeSet::new();
        for actor in &self.global_actors {
            ensure!(
                actor.source.role == super::ai::SourceRole::Fix,
                "global actor source must be Fix-owned"
            );
            ensure!(
                !global_sources.contains(&actor.source),
                "duplicate global actor source identity"
            );
            global_sources.push(actor.source.clone());
            ensure!(
                global_persos.insert(actor.perso.path.clone()),
                "duplicate global actor perso reference"
            );
        }
        ensure!(
            !self.nodes.is_empty() && self.nodes.len() <= 100_000,
            "invalid scene node count"
        );
        let mut seen = BTreeSet::new();
        for node in &self.nodes {
            ensure!(
                node.properties.opacity.is_finite(),
                "nonfinite node opacity"
            );
            if let Some(kind) = node.properties.source_kind {
                ensure!(
                    match node.kind {
                        NodeKind::World => kind == 0,
                        NodeKind::Sector => kind == 8,
                        NodeKind::Perso => kind == 4,
                        NodeKind::Object => kind == 0xd || kind == 0x15,
                        NodeKind::Unknown(n) => kind == n,
                    },
                    "source node kind disagrees with useful node kind"
                );
            }
            if let Some(lod_count) = node.properties.source_visual_lod_count {
                ensure!(
                    lod_count > 0 && matches!(node.properties.source_kind, Some(0xd | 0x15)),
                    "source visual LOD count requires a type-13/21 physical visual"
                );
            }
            ensure!(
                !node.id.is_empty()
                    && node.id.split('/').all(|s| !s.is_empty()
                        && s.chars()
                            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')),
                "invalid scene node ID"
            );
            ensure!(
                node.id.rsplit_once('/').map(|(p, _)| p) == node.parent.as_deref(),
                "scene ID does not match its parent path"
            );
            if let Some(parent) = &node.parent {
                ensure!(
                    seen.contains(parent),
                    "scene parent missing or not before child"
                );
            }
            ensure!(seen.insert(node.id.clone()), "duplicate scene node ID");
            for t in node
                .transform
                .iter()
                .chain(&node.properties.initial_global_transform)
            {
                ensure!(
                    t.translation
                        .iter()
                        .chain(t.rotation.iter().flatten())
                        .chain(t.basis.iter().flatten())
                        .all(|n| n.is_finite()),
                    "nonfinite scene transform"
                );
            }
        }
        let nodes: std::collections::BTreeMap<_, _> =
            self.nodes.iter().map(|n| (n.id.as_str(), n)).collect();
        for node in &self.nodes {
            if let Some(membership) = &node.properties.actor_sector {
                ensure!(
                    node.kind == NodeKind::Perso,
                    "actor sector state on a non-actor node"
                );
                if let Some(current) = &membership.current {
                    ensure!(
                        nodes.get(current.as_str()).is_some_and(|candidate| {
                            candidate.kind == NodeKind::Sector && candidate.sector.is_some()
                        }),
                        "actor current sector is missing: {current}"
                    );
                }
            }
            if let Some(sector) = &node.sector {
                ensure!(
                    node.kind == NodeKind::Sector,
                    "sector component on non-sector node"
                );
                ensure!(
                    !sector.name.contains('\0') && sector.name.chars().all(|c| u32::from(c) <= 255),
                    "invalid sector name"
                );
                if let Some(boundary) = &sector.boundary {
                    boundary.validate()?;
                }
                for id in sector
                    .graphics
                    .iter()
                    .chain(&sector.optional_graphics)
                    .map(|s| &s.sector)
                    .chain(&sector.collision)
                    .chain(&sector.activity)
                    .chain(sector.sound.iter().map(|s| &s.sector))
                    .chain(
                        sector
                            .boundary
                            .iter()
                            .flat_map(|b| &b.surfaces)
                            .filter_map(|s| s.sector.as_ref()),
                    )
                {
                    ensure!(
                        nodes
                            .get(id.as_str())
                            .is_some_and(|n| n.kind == NodeKind::Sector && n.sector.is_some()),
                        "missing sector node: {id}"
                    );
                }
                for id in &sector.persos {
                    ensure!(
                        nodes
                            .get(id.as_str())
                            .is_some_and(|n| n.kind == NodeKind::Perso),
                        "missing sector perso node: {id}"
                    );
                }
            }
        }
        Ok(())
    }
}

/// Scene-owned membership and routing. All node IDs refer to this Scene.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Sector {
    pub name: String,
    pub virtual_sector: u8,
    pub activation: u32,
    pub environments: Vec<AssetRef<super::environment::Environment>>,
    pub static_lights: Vec<AssetRef<super::light::Light>>,
    pub dynamic_lights: Vec<AssetRef<super::light::Light>>,
    /// Music requests made when the main actor enters this sector.
    #[serde(default)]
    pub sound_events: Vec<SectorSoundEvent>,
    pub boundary: Option<SectorBoundary>,
    pub persos: Vec<String>,
    pub graphics: Vec<SectorVisibility>,
    pub optional_graphics: Vec<SectorVisibility>,
    pub collision: Vec<String>,
    pub activity: Vec<String>,
    pub sound: Vec<SectorSoundPropagation>,
    /// Source bytes following the virtual-sector flag; their semantics are unresolved.
    pub unknown: [u8; 3],
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SectorVisibility {
    pub sector: String,
    pub level: u16,
    pub unknown: u16,
}
/// 004480e0: applies when coming from `from` (any sector when absent), in a game
/// state matching the mask.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SectorSoundEvent {
    pub game_state: u8,
    pub from: Option<String>,
    pub event: Option<super::audio::SoundEventLink>,
}
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SectorSoundPropagation {
    pub sector: String,
    pub volume: i32,
}
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SectorBoundary {
    pub positions: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub surfaces: Vec<SectorSurface>,
}
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SectorSurface {
    /// A crossed face can lead to another sector. A null target is retained.
    pub sector: Option<String>,
    pub triangles: Vec<[u16; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub vertex_indices: Vec<u16>,
    pub texcoords: Vec<[f32; 2]>,
    pub uv_indices: Vec<[u16; 3]>,
}
impl SectorBoundary {
    pub fn validate(&self) -> Result<()> {
        ensure!(
            !self.positions.is_empty() && self.positions.len() <= i16::MAX as usize,
            "invalid sector boundary point count"
        );
        ensure!(
            self.normals.is_empty() || self.normals.len() == self.positions.len(),
            "sector boundary normal count mismatch"
        );
        ensure!(
            self.positions
                .iter()
                .chain(&self.normals)
                .flatten()
                .all(|v| v.is_finite()),
            "nonfinite sector boundary"
        );
        ensure!(
            self.surfaces.len() <= i16::MAX as usize,
            "too many sector surfaces"
        );
        for surface in &self.surfaces {
            ensure!(
                surface.texcoords.len() <= i16::MAX as usize
                    && surface.texcoords.iter().flatten().all(|v| v.is_finite()),
                "invalid sector surface UVs"
            );
            ensure!(
                surface.uv_indices.is_empty()
                    || surface.uv_indices.len() == surface.triangles.len(),
                "sector surface UV index count mismatch"
            );
            ensure!(
                surface
                    .uv_indices
                    .iter()
                    .flatten()
                    .all(|&v| usize::from(v) < surface.texcoords.len()),
                "sector UV index out of range"
            );
            ensure!(
                surface.triangles.len() <= i16::MAX as usize
                    && surface.vertex_indices.len() <= i16::MAX as usize,
                "too many sector triangles/vertices"
            );
            ensure!(
                surface.normals.is_empty() || surface.normals.len() == surface.triangles.len(),
                "sector surface normal count mismatch"
            );
            ensure!(
                surface.normals.iter().flatten().all(|v| v.is_finite()),
                "nonfinite sector surface normal"
            );
            ensure!(
                surface
                    .triangles
                    .iter()
                    .flatten()
                    .chain(&surface.vertex_indices)
                    .all(|&v| usize::from(v) < self.positions.len()),
                "sector boundary index out of range"
            );
        }
        Ok(())
    }
}
