//! Persisted native characters and family/configuration-specialized animation libraries.
use super::{
    Project,
    animation::{self, NativeAnimation, Pose},
    disk_path, quoted, vec3, vector,
};
use crate::model::{
    AssetPath, AssetRef, animation::*, character::*, content::ContentSource,
    geometry::SourceTransform, io::Content, mechanics::*,
};
use anyhow::{Context, Result, ensure};
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt::Write as _,
    sync::Arc,
};

fn label(name: &str) -> String {
    let text: String = name
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    if text.is_empty() {
        "unnamed".into()
    } else {
        text
    }
}
pub(super) fn perso_path(project: &Project, perso: &Perso) -> String {
    project.level_path(&format!(
        "persos/{}__{}.tscn",
        label(&perso.name),
        &super::digest(perso.path.as_str().as_bytes())[..10]
    ))
}
struct Part {
    slot: u16,
    restored: bool,
    instance: Option<String>,
    physical_contact: Option<(crate::model::collision::CollisionMesh, Vec<SourceTransform>)>,
    action: Option<String>,
    scale: Option<[f32; 3]>,
    configuration: String,
    selected: bool,
}
impl Part {
    fn node(&self, channel: u16) -> String {
        format!(
            "Channels/channel_{}/{}part_{}",
            channel,
            if self.restored { "reset_" } else { "" },
            self.slot
        )
    }
}

fn payload_directory(project: &Project, configuration: &str) -> String {
    project.level_path(&format!(
        "characters/configuration_payloads/{}",
        super::digest(configuration.as_bytes())
    ))
}

fn payload_path(project: &Project, configuration: &str, restored: bool, slot: u16) -> String {
    format!(
        "{}/{}/payload_{slot}.tscn",
        payload_directory(project, configuration),
        if restored { "reset" } else { "normal" }
    )
}

/// A fully converted native payload, shared by every actor/channel using this
/// source slot. Only its bank binding is actor-relative and assigned per use.
fn export_payload(
    project: &mut Project,
    source: &mut impl ContentSource,
    part: &Part,
) -> Result<()> {
    let path = payload_path(project, &part.configuration, part.restored, part.slot);
    if project.generated.contains(&path) {
        return Ok(());
    }
    project.reserve(&path)?;
    let name = format!("payload_{}", super::digest(path.as_bytes()));
    writeln!(
        project.builder,
        "    var {name} = Node3D.new()\n    {name}.set_script(native_resource(\"res://addons/astrolabe/character/configured_payload.gd\"))\n    {name}.name = \"payload_{}\"\n    {name}.original_slot = {}",
        part.slot, part.slot
    )?;
    if let Some(action) = &part.action {
        writeln!(
            project.builder,
            "    {name}.action = native_resource({})",
            quoted(action)
        )?;
    }
    if let Some(instance) = &part.instance {
        writeln!(
            project.builder,
            "    var {name}_visual = native_resource({}).instantiate()\n    {name}_visual.name = \"Visual\"\n    {name}.add_child({name}_visual)\n    {name}_visual.owner = {name}",
            quoted(instance)
        )?;
    }
    if let Some((mesh, transforms)) = &part.physical_contact {
        let transform = transforms
            .iter()
            .fold(String::from("Transform3D.IDENTITY"), |outer, value| {
                format!("({outer} * {})", super::scene::transform(value))
            });
        let area = format!("{name}_contact");
        writeln!(
            project.builder,
            "    var {area} = Area3D.new()\n    {area}.name = \"PhysicalContact\"\n    {area}.disable_mode = CollisionObject3D.DISABLE_MODE_REMOVE\n    {area}.collision_layer = 16\n    {area}.collision_mask = 0\n    {area}.monitoring = false\n    {area}.monitorable = true\n    {area}.set_meta(\"physical_object_contact\", true)\n    {area}.transform = {}\n    {name}.add_child({area})\n    {area}.owner = {name}",
            transform
        )?;
        project.collision_shapes(
            mesh,
            source,
            &area,
            &name,
            &format!("{name}_collision"),
            false,
        )?;
    }
    if let Some([x, y, z]) = part.scale {
        writeln!(project.builder, "    {name}.scale = {}", vec3([x, z, y]))?;
    }
    writeln!(
        project.builder,
        "    save_scene({name}, {})\n    {name}.free()",
        quoted(&format!("res://{path}"))
    )?;
    Ok(())
}

fn export_bank_catalog(
    project: &mut Project,
    config: &ObjectList,
    restored: bool,
) -> Result<String> {
    let table = if restored {
        config
            .reset_parts
            .as_ref()
            .context("reset catalogue requires its source table")?
    } else {
        &config.parts
    };
    let path = format!(
        "{}/{}.tres",
        payload_directory(project, config.path.as_str()),
        if restored { "reset" } else { "normal" }
    );
    if !project.generated.contains(&path) {
        let mut links = String::new();
        let mut scenes = Vec::with_capacity(table.len());
        for (slot, part) in table.iter().enumerate() {
            if part.kind == ObjectPartKind::Absent {
                scenes.push("null".into());
            } else {
                let payload =
                    payload_path(project, config.path.as_str(), restored, slot.try_into()?);
                ensure!(
                    project.generated.contains(&payload),
                    "native bank catalogue requires payload {payload}"
                );
                writeln!(
                    links,
                    "[ext_resource type=\"PackedScene\" path={} id=\"payload_{slot}\"]",
                    quoted(&format!("res://{payload}"))
                )?;
                scenes.push(format!("ExtResource(\"payload_{slot}\")"));
            }
        }
        project.write(path.clone(), format!(
            "[gd_resource type=\"Resource\" load_steps={} format=3]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/character/configured_bank_catalog.gd\" id=\"script\"]\n{links}\n[resource]\nresource_local_to_scene = false\nscript = ExtResource(\"script\")\nsource_id = {}\nrestored = {restored}\npayload_scenes = Array[PackedScene]([{}])\n",
            links.lines().count() + 2, quoted(config.path.as_str()), scenes.join(", ")
        ).as_bytes())?;
    }
    Ok(format!("res://{path}"))
}
pub(super) fn export_configuration(project: &mut Project, config: &ObjectList) -> Result<String> {
    config.validate()?;
    let path = disk_path(
        &project.selection,
        &config.path,
        "native-configuration.tres",
    );
    if !project.generated.contains(&path) {
        let order = (0..config.parts.len())
            .map(|n| n.to_string())
            .collect::<Vec<_>>()
            .join(",");
        // Speech animation codes (0041e4c0): object entry bytes +0e..+10, three
        // per original slot; entries whose +0c kind word is ffff are skipped.
        let speech_codes = config
            .parts
            .iter()
            .flat_map(|p| p.unknown[4..7].iter().copied())
            .map(|b| b.to_string())
            .collect::<Vec<_>>()
            .join(",");
        let object_kinds = config
            .parts
            .iter()
            .map(|p| match p.kind {
                ObjectPartKind::Absent => "255",
                ObjectPartKind::Model => "0",
                ObjectPartKind::Action => "5",
            })
            .collect::<Vec<_>>()
            .join(",");
        project.write(path.clone(), format!("[gd_resource type=\"Resource\" load_steps=2 format=3]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/character/configuration.gd\" id=\"script\"]\n[resource]\nresource_local_to_scene = true\nscript = ExtResource(\"script\")\nsource_id = {}\npayload_order = PackedInt32Array({order})\nhas_reset_payloads = {}\nrestored = false\nspeech_codes = PackedByteArray({speech_codes})\nobject_kinds = PackedByteArray({object_kinds})\n", quoted(config.path.as_str()), config.reset_parts.is_some()).as_bytes())?;
    }
    Ok(format!("res://{path}"))
}
struct State {
    state: CharacterState,
    clip: Option<Arc<AnimationClip>>,
    frames: Vec<BTreeMap<u16, Pose>>,
}

fn movement_collision(
    project: &mut Project,
    source: &mut impl ContentSource,
    perso: &Perso,
    actor: &str,
    base: &str,
) -> Result<Option<String>> {
    let Some(collisions) = &perso.collisions else {
        return Ok(None);
    };
    collisions.validate()?;
    let group = &collisions.groups[2];
    let Some(reference) = &group.profile else {
        return Ok(None);
    };
    let profile = source.load(reference)?;
    profile.validate_reference(&reference.path)?;
    profile.validate()?;
    if let Some(id) = group.active {
        profile.selection(id)?;
    }
    let Some(geometry) = &profile.geometry else {
        return Ok(None);
    };
    let past_slots = profile
        .selections
        .iter()
        .flat_map(|s| &s.zones)
        .filter(|z| usize::from(z.index) >= geometry.slots.len())
        .count();
    if past_slots > 0 {
        project.diagnostic(format!(
            "{}: {past_slots} zone activation entries name zones past the {} geometry slots and enable nothing (stand-in zone-past-slots)",
            profile.path,
            geometry.slots.len()
        ));
    }
    let selected = |id| -> BTreeSet<_> {
        profile
            .selections
            .iter()
            .find(|s| Some(s.id) == id)
            .into_iter()
            .flat_map(|s| &s.zones)
            .map(|z| usize::from(z.index))
            .collect()
    };
    let active = selected(group.active);
    let mut shapes = Vec::new();
    for (slot, reference) in geometry.slots.iter().enumerate() {
        let Some(reference) = reference else {
            continue;
        };
        let collision = source.load(reference)?;
        collision.validate_reference(&reference.path)?;
        let mesh = collision.resolve(source)?;
        for name in project.collision_shapes(
            &mesh,
            source,
            actor,
            actor,
            &format!("{actor}_movement_{slot}"),
            true,
        )? {
            let node = name.split_once("_movement_").unwrap().1;
            writeln!(
                project.builder,
                "    {name}.name = \"Movement_{node}\"\n    {name}.set_meta(\"source_zone\", {slot})\n    {name}.set_meta(\"source_collision\", {})\n    {actor}._set_movement_shape_active({name}, {})",
                quoted(reference.path.as_str()),
                active.contains(&slot)
            )?;
            shapes.push((slot, format!("Movement_{node}")));
        }
    }
    if shapes.is_empty() {
        return Ok(None);
    }
    writeln!(
        project.builder,
        "    {actor}.collision_layer = 2\n    {actor}.collision_mask = 1"
    )?;
    let Some(activations) = &profile.activations else {
        return Ok(None);
    };
    let mut cases: BTreeMap<Option<u32>, Vec<String>> = BTreeMap::new();
    for activation in activations {
        cases
            .entry(activation.selection)
            .or_default()
            .push(activation.state.to_string());
    }
    let mut script = format!(
        "extends {}\n## Compiled state activation of persisted native movement shapes.\nfunc _state_movement_collision(id: int) -> void:\n    super._state_movement_collision(id)\n    match id:\n",
        quoted(base)
    );
    for (selection, states) in cases {
        writeln!(script, "        {}:", states.join(", "))?;
        let active = selected(selection);
        for (slot, node) in &shapes {
            writeln!(
                script,
                "            _set_movement_shape_active(${node}, {})",
                active.contains(slot)
            )?;
        }
    }
    script.push_str("        _: pass\n");
    // Content-addressed beside its base, so equal activation tables share one script.
    let path = format!(
        "{}/movement_{}.gd",
        base.trim_start_matches("res://")
            .rsplit_once('/')
            .context("movement script base has a directory")?
            .0,
        &super::digest(script.as_bytes())[..12]
    );
    if !project.generated.contains(&path) {
        project.write(path.clone(), script.as_bytes())?;
    }
    let script = format!("res://{path}");
    writeln!(
        project.builder,
        "    {actor}.set_script(native_resource({}))",
        quoted(&script)
    )?;
    Ok(Some(script))
}

fn auxiliary_collision(
    project: &mut Project,
    source: &mut impl ContentSource,
    perso: &Perso,
    family: &Family,
    actor: &str,
    group_index: usize,
) -> Result<()> {
    let Some(collisions) = &perso.collisions else {
        return Ok(());
    };
    collisions.validate()?;
    let group = &collisions.groups[group_index];
    let (label, native_type, layer) = match group_index {
        1 => ("ZDE", "Area3D", 4),
        3 => ("ZDR", "StaticBody3D", 8),
        _ => unreachable!("auxiliary collision group"),
    };
    let Some(reference) = &group.profile else {
        return Ok(());
    };
    let profile = source.load(reference)?;
    profile.validate_reference(&reference.path)?;
    profile.validate()?;
    if let Some(id) = group.active {
        profile.selection(id)?;
    }
    let Some(geometry) = &profile.geometry else {
        return Ok(());
    };
    let selected = |id| -> BTreeSet<_> {
        profile
            .selections
            .iter()
            .find(|selection| Some(selection.id) == id)
            .into_iter()
            .flat_map(|selection| &selection.zones)
            .map(|zone| usize::from(zone.index))
            .collect()
    };
    let fallback_active = selected(group.active);
    let active_states = |slot: usize| -> Vec<i32> {
        if let Some(activations) = &profile.activations {
            activations
                .iter()
                .filter(|activation| selected(activation.selection).contains(&slot))
                .map(|activation| i32::from(activation.state))
                .collect()
        } else if fallback_active.contains(&slot) {
            family.states.iter().map(|state| state.id as i32).collect()
        } else {
            Vec::new()
        }
    };
    let initial_state = perso.current_state.or(perso.initial_state);
    let area = format!("{actor}_{}", label.to_lowercase());
    writeln!(
        project.builder,
        "    var {area} = {native_type}.new()\n    {area}.name = \"{label}\"\n    {area}.collision_layer = {layer}\n    {area}.collision_mask = 0\n    {actor}.add_child({area})\n    {area}.owner = {actor}"
    )?;
    if group_index == 1 {
        writeln!(
            project.builder,
            "    {area}.monitoring = false\n    {area}.monitorable = true"
        )?;
    }
    for (slot, reference) in geometry.slots.iter().enumerate() {
        let Some(reference) = reference else {
            continue;
        };
        let collision = source.load(reference)?;
        collision.validate_reference(&reference.path)?;
        let mesh = collision.resolve(source)?;
        let names = project.collision_shapes(
            &mesh,
            source,
            &area,
            actor,
            &format!("{actor}_{}_{slot}", label.to_lowercase()),
            true,
        )?;
        let states = active_states(slot);
        let state_array = format!(
            "PackedInt32Array([{}])",
            states
                .iter()
                .map(i32::to_string)
                .collect::<Vec<_>>()
                .join(", ")
        );
        for name in names {
            writeln!(
                project.builder,
                "    {name}.name = {}\n    {name}.set_meta(\"source_zone\", {slot})\n    {name}.set_meta(\"source_active_states\", {state_array})\n    {actor}._set_zde_shape_active({name}, {})",
                quoted(&format!(
                    "{label}_{slot}_{}",
                    name.rsplit('_').next().unwrap_or("shape")
                )),
                initial_state.is_some_and(|state| states.contains(&(state as i32)))
            )?;
        }
    }
    Ok(())
}

/// Save typed pickup properties on the actor. Identity strings only join
/// catalogue Resources; runtime code never decodes source records or JSON.
pub(super) fn export_stock(project: &mut Project, perso: &Perso, name: &str) -> Result<()> {
    writeln!(
        project.builder,
        "    {name}.set_meta(\"source_stock_bound\", true)"
    )?;
    if let Some(stock) = &perso.inventory_stock {
        let key = |identity: &Option<crate::model::ai::SourceObjectIdentity>| -> Result<String> {
            Ok(identity
                .as_ref()
                .map(serde_json::to_string)
                .transpose()?
                .unwrap_or_default())
        };
        writeln!(
            project.builder,
            "    var {name}_stock: Resource = load(\"res://addons/astrolabe/character/inventory_stock.gd\").new()\n    {name}_stock.resource_local_to_scene = true\n    {name}_stock.category_key = {}\n    {name}_stock.item_key = {}\n    {name}_stock.count = {}\n    {name}.set_meta(\"source_stock\", {name}_stock)",
            quoted(&key(&stock.category)?),
            quoted(&key(&stock.item)?),
            stock.quantity
        )?;
    }
    Ok(())
}

pub(super) fn export_perso(
    project: &mut Project,
    source: &mut impl ContentSource,
    perso: &Perso,
    written: &mut BTreeSet<AssetPath>,
) -> Result<()> {
    if !written.insert(perso.path.clone()) {
        return Ok(());
    }
    let family = source.load(&perso.family)?;
    family.validate_reference(&perso.family.path)?;
    family.validate()?;
    for id in [
        perso.initial_state,
        perso.current_state,
        perso.secondary_state,
    ]
    .into_iter()
    .flatten()
    {
        ensure!(
            family.states.iter().any(|s| s.id == id),
            "perso state missing from family"
        );
    }
    let configuration = perso.configuration.as_ref();
    let mut references: BTreeSet<AssetPath> = perso
        .configuration
        .iter()
        .chain(perso.initial_configuration.iter())
        .map(|r| r.path.clone())
        .collect();
    if let Some(brain) = &perso.brain {
        let model = source.load(&brain.model)?;
        model.validate_reference(&brain.model.path)?;
        references.extend(
            model
                .configuration_references()
                .into_iter()
                .map(|r| r.path.clone()),
        );
    }
    let mut configurations = Vec::new();
    for path in &references {
        let reference = AssetRef::<ObjectList>::from_path(path.clone());
        let value = source.load(&reference)?;
        value.validate_reference(path)?;
        value.validate()?;
        configurations.push(value);
    }
    // The target library is specialized in this active level; no Fix binding is cached globally.
    let key = format!(
        "{}|{}|{}",
        family.path,
        configuration.map_or("none", |r| r.path.as_str()),
        references
            .iter()
            .map(AssetPath::as_str)
            .collect::<Vec<_>>()
            .join("|")
    );
    let rig_id = format!("rig_{}", &super::digest(key.as_bytes())[..12]);
    if !project.character_rigs.contains(&rig_id) {
        export_rig(
            project,
            source,
            &family,
            &configurations,
            configuration.map(|r| &r.path),
            &rig_id,
            written,
        )?;
        project.character_rigs.insert(rig_id.clone());
    }
    let path = perso_path(project, perso);
    project.actors.insert(perso.path.as_str().to_owned());
    let controller = format!(
        "res://{}/actions.gd",
        rig_directory(project, &family, &rig_id)
    );
    let name = format!(
        "perso_{}",
        &super::digest(perso.path.as_str().as_bytes())[..12]
    );
    let state = perso
        .current_state
        .or(perso.initial_state)
        .map_or(-1, i64::from);
    writeln!(
        project.builder,
        "    var {name} = {rig_id}(native_resource({}))\n    {name}.name = {}\n    {name}.set_meta(\"source_perso_name\", {})\n    {name}.set_meta(\"source_perso\", {})",
        quoted(&controller),
        quoted(&label(&perso.name)),
        quoted(&perso.name),
        quoted(perso.path.as_str())
    )?;
    writeln!(
        project.builder,
        "    {name}.set_meta(\"source_object_types\", PackedInt32Array([{}, {}, {}]))",
        perso.object_types[0], perso.object_types[1], perso.object_types[2]
    )?;
    export_stock(project, perso, &name)?;
    writeln!(
        project.builder,
        "    {name}.source_custom_bits = {}",
        perso.custom_bits
    )?;
    if let Some(capabilities) = perso.capabilities {
        writeln!(
            project.builder,
            "    {name}.source_capabilities = {capabilities}\n    {name}.source_capabilities_ready = true"
        )?;
    }
    if let Some(activation) = perso.activation {
        writeln!(
            project.builder,
            "    {name}.source_activation_known = true\n    {name}.source_object_active = {}\n    {name}.source_return_suppressed = {}\n    {name}.source_kill_resets_components = {}",
            activation.active, activation.return_suppressed, activation.reset_on_kill
        )?;
    }
    if let Some(reference) = &perso.picking_bounds {
        let bounds = source.load(reference)?;
        bounds.validate_reference(&reference.path)?;
        let mesh = bounds.resolve(source)?;
        let Some(crate::model::collision::CollisionElement::Spheres(spheres)) =
            mesh.elements.first()
        else {
            anyhow::bail!("{} picking bounds need first sphere element", perso.path);
        };
        let center = spheres
            .first()
            .context("picking bounds have no first sphere")?
            .center;
        let position = mesh.positions[usize::from(center)];
        writeln!(
            project.builder,
            "    var {name}_picking = Marker3D.new()\n    {name}_picking.name = \"PickingCenter\"\n    {name}_picking.position = {}\n    {name}.add_child({name}_picking)\n    {name}_picking.owner = {name}\n    {name}.source_picking_center_path = ^\"PickingCenter\"",
            vec3(super::vector(position))
        )?;
    }
    writeln!(
        project.builder,
        "    {name}.source_motion_binding_present = {}",
        perso.motion_binding_present
    )?;
    if let Some(microphone) = &perso.microphone {
        let rotation = crate::model::geometry::SourceTransform {
            basis: microphone.local_transform.rotation,
            ..microphone.local_transform.clone()
        };
        writeln!(
            project.builder,
            "    {name}.get_node(\"SoundEmitter\").microphone_basis = ({}).basis\n    {name}.get_node(\"SoundEmitter\").microphone_basis_known = true\n    {name}.get_node(\"SoundEmitter\").microphone_tracks = {}",
            super::scene::transform(&rotation),
            microphone.eligible != 0
        )?;
    }
    if let Some(component) = &perso.particles {
        if component.selected.is_some() || component.enabled {
            project.diagnostic(format!(
                "{} has an initial selected/active particle emission; the actor is exported without that emission",
                perso.path
            ));
        }
        writeln!(
            project.builder,
            "    var {name}_particles = Node3D.new()\n    {name}_particles.name = \"ParticleSource\"\n    {name}_particles.set_script(load(\"res://addons/astrolabe/character/particle_source.gd\"))\n    {name}.add_child({name}_particles)\n    {name}_particles.owner = {name}"
        )?;
    }
    auxiliary_collision(project, source, perso, &family, &name, 1)?;
    auxiliary_collision(project, source, perso, &family, &name, 3)?;
    let root_script =
        movement_collision(project, source, perso, &name, &controller)?.unwrap_or(controller);
    let choices = configurations
        .iter()
        .map(|config| {
            export_configuration(project, config)
                .map(|path| format!("native_resource({})", quoted(&path)))
        })
        .collect::<Result<Vec<_>>>()?
        .join(",");
    writeln!(
        project.builder,
        "    var {name}_configurations: Array[Resource] = [{choices}]\n    {name}.source_configuration_choices = {name}_configurations"
    )?;
    if let Some(config) = configuration {
        writeln!(
            project.builder,
            "    {name}.source_configuration = native_resource({})",
            quoted(&format!(
                "res://{}",
                disk_path(
                    &project.selection,
                    &config.path,
                    "native-configuration.tres"
                )
            ))
        )?;
    }
    if let Some(initial) = &perso.initial_configuration {
        writeln!(
            project.builder,
            "    {name}.source_initial_configuration = native_resource({})",
            quoted(&format!(
                "res://{}",
                disk_path(
                    &project.selection,
                    &initial.path,
                    "native-configuration.tres"
                )
            ))
        )?;
    }
    if let Some(shadow) = &perso.shadow
        && shadow.quality != 0
    {
        writeln!(
            project.builder,
            "    {name}.source_shadow_quality = {}\n    {name}.source_shadow_scale = Vector2({}, {})",
            shadow.quality, shadow.scale[0], shadow.scale[1]
        )?;
    }
    if let Some(points) = perso.hit_points {
        writeln!(
            project.builder,
            "    var {name}_hit_points = load(\"res://addons/astrolabe/character/hit_points.gd\").new()\n    {name}_hit_points.resource_local_to_scene = true\n    {name}_hit_points.current = {}\n    {name}_hit_points.maximum = {}\n    {name}_hit_points.limit = {}\n    {name}_hit_points.initial = {}\n    {name}.source_hit_points = {name}_hit_points",
            points.current, points.maximum, points.limit, points.current
        )?;
    }
    writeln!(
        project.builder,
        "    {name}.initial_state = {state}\n    {name}.current_state = {state}\n    if {state} >= 0:\n        apply_initial_pose({name}, {name}.get_node(\"AnimationPlayer\").get_animation(\"state_{state}\"))"
    )?;
    if let Some(camera) = &perso.camera {
        let framing = &camera.parameters[1];
        let initial = &camera.parameters[0];
        let initially_current = framing.registered_viewport() == Some(1);
        writeln!(
            project.builder,
            "    var {name}_camera = Camera3D.new()\n    {name}_camera.name = \"SourceCamera\"\n    {name}_camera.set_script(load(\"res://addons/astrolabe/camera/source_camera.gd\"))\n    {name}_camera.rotation.y = PI\n    {name}_camera.keep_aspect = Camera3D.KEEP_WIDTH\n    {name}_camera.fov = {}\n    {name}_camera.near = {}\n    {name}_camera.far = {}\n    {name}_camera.motion_mode = {}\n    {name}_camera.initial_motion_mode = {}\n    {name}_camera.actor_offset = {}\n    {name}_camera.look_offset = {}\n    {name}_camera.mode_zero_target_offset = {}\n    {name}_camera.mode_zero_actor_offset = {}\n    {name}_camera.mode_zero_look_offset = {}\n    {name}_camera.mode_zero_distance = {}\n    {name}_camera.mode_zero_yaw_limits = Vector2({}, {})\n    {name}_camera.source_shift_alpha = {}\n    {name}_camera.mode_zero_pitch_limits = Vector2({}, {})\n    {name}_camera.mode_zero_parameter_flags = {}\n    {name}_camera.source_mode_zero_action_flags = {}\n    {name}_camera.mode_zero_target_child_index = {}\n    {name}_camera.initially_current = {}\n    {name}.add_child({name}_camera)\n    {name}_camera.owner = {name}",
            framing.horizontal_fov.to_degrees(),
            camera.clip_planes[0],
            camera.clip_planes[1],
            framing.mode,
            initial.mode,
            vec3(vector(framing.actor_offset)),
            vec3(vector(framing.look_offset)),
            vec3(vector(framing.target_offset)),
            vec3(vector(framing.actor_offset)),
            vec3(vector(framing.look_offset)),
            format_args!("Vector2({},{})", framing.distance[0], framing.distance[1]),
            framing.yaw,
            framing.shift_alpha(),
            framing.shift_alpha(),
            framing.pitch,
            framing.shift_teta(),
            framing.angle_flags(),
            framing.controller_flags(),
            framing.target_child_index(),
            initially_current
        )?;
        writeln!(
            project.builder,
            "    {name}_camera.owner_motion_binding_present = {}\n    {name}_camera.source_initial_horizontal_fov = {}\n    {name}_camera.initially_registered = {}\n    {name}_camera.initial_viewport_context = {}\n    {name}_camera.initial_secondary_registered = {}\n    {name}_camera.initial_secondary_viewport_context = {}\n    {name}_camera.initial_auxiliary_viewport_context = {}",
            camera.owner_motion_binding_present,
            initial.horizontal_fov,
            framing.registration_active(),
            framing.viewport_context(),
            camera.parameters[3].registration_active(),
            camera.parameters[3].viewport_context(),
            camera.parameters[2].viewport_context()
        )?;
        writeln!(
            project.builder,
            "    var {name}_camera_initial = load(\"res://addons/astrolabe/camera/framing.gd\").new()\n    {name}_camera_initial.motion_mode = {}\n    {name}_camera_initial.target_offset = {}\n    {name}_camera_initial.actor_offset = {}\n    {name}_camera_initial.look_offset = {}\n    {name}_camera_initial.distance = Vector2({}, {})\n    {name}_camera_initial.yaw_limits = Vector2({}, {})\n    {name}_camera_initial.pitch_limits = Vector2({}, {})\n    {name}_camera_initial.shift_alpha = {}\n    {name}_camera_initial.parameter_flags = {}\n    {name}_camera_initial.action_flags = {}\n    {name}_camera_initial.target_child_index = {}\n    {name}_camera_initial.horizontal_fov = {}\n    {name}_camera.initial_framing = {name}_camera_initial",
            initial.mode,
            vec3(vector(initial.target_offset)),
            vec3(vector(initial.actor_offset)),
            vec3(vector(initial.look_offset)),
            initial.distance[0],
            initial.distance[1],
            initial.yaw,
            initial.shift_alpha(),
            initial.pitch,
            initial.shift_teta(),
            initial.shift_alpha(),
            initial.angle_flags(),
            initial.controller_flags(),
            initial.target_child_index(),
            initial.horizontal_fov,
        )?;
        writeln!(
            project.builder,
            "    {name}_camera_initial.viewport_registered = {}\n    {name}_camera_initial.viewport_context = {}",
            initial.registration_active(),
            initial.viewport_context()
        )?;
        for (owner, parameters) in [
            (format!("{name}_camera"), framing),
            (format!("{name}_camera_initial"), initial),
        ] {
            let limits = parameters.follow_linear_speed_limits();
            writeln!(
                project.builder,
                "    {owner}.follow_linear_speed_limits = Vector2({}, {})\n    {owner}.follow_linear_response_distance = {}\n    {owner}.follow_linear_acceleration_divisor = {}\n    {owner}.follow_angular_speed = {}\n    {owner}.follow_angular_response_scale = {}\n    {owner}.follow_angular_acceleration_divisor = {}\n    {owner}.follow_view_angles = {}\n    {owner}.follow_view_angle_speed = {}",
                limits[0],
                limits[1],
                parameters.follow_linear_response_distance(),
                initial.follow_linear_acceleration_divisor(),
                parameters.follow_angular_speed(),
                parameters.follow_angular_response_scale(),
                parameters.follow_angular_acceleration_divisor(),
                vec3(parameters.follow_view_angles()),
                parameters.follow_view_angle_speed(),
            )?;
            writeln!(
                project.builder,
                "    {owner}.follow_controls_present = true"
            )?;
        }
        writeln!(
            project.builder,
            "    {name}_camera.static_obstruction_frames = {}",
            camera.static_retry_frames()
        )?;
        // Source camera local -Y becomes the converted actor's +Z. Godot's
        // camera looks along local -Z, hence the child half-turn above.
        project.diagnostic(format!(
            "{}: source parameter set 1 supplies active camera framing/registration and set 0 supplies the reset preset and linear acceleration divisor; the scene binds the exact MainActor target; native mode-0 follow applies source motion controls to the owner pose; Type3 multi-contact sliding, target-roll publication and 0051ec70 recovery remain explicit conditional gaps",
            perso.path
        ));
    }
    let mut routes = Vec::new();
    let mut progress = Vec::new();
    let mut samples = Vec::new();
    let mut previous_points = Vec::new();
    let mut previous_samples = Vec::new();
    for binding in &perso.routes {
        routes.push(if let Some(reference) = &binding.route {
            let route = source.load(reference)?;
            route.validate_reference(&reference.path)?;
            let path = super::route::export_route(project, source, &route)?;
            format!("load({})", quoted(&format!("res://{path}")))
        } else {
            "null".into()
        });
        progress.push(binding.progress[0].to_string());
        samples.push(binding.progress[1].to_string());
        let previous = |v: u8| if v == 255 { "-1".into() } else { v.to_string() };
        previous_points.push(previous(binding.progress[2]));
        previous_samples.push(previous(binding.progress[3]));
    }
    if !routes.is_empty() {
        writeln!(
            project.builder,
            "    {name}.source_routes.assign([{}])\n    {name}.source_route_points = PackedInt32Array([{}])\n    {name}.source_route_samples = PackedInt32Array([{}])\n    {name}.source_route_previous_points = PackedInt32Array([{}])\n    {name}.source_route_previous_samples = PackedInt32Array([{}])",
            routes.join(", "),
            progress.join(", "),
            samples.join(", "),
            previous_points.join(", "),
            previous_samples.join(", ")
        )?;
    }
    super::ai::component(project, source, perso, &name, written)?;
    if let Some(placed) = placed_script(
        project,
        source,
        perso,
        &root_script,
        &rig_directory(project, &family, &rig_id),
    )? {
        writeln!(
            project.builder,
            "    replace_root_script({name}, native_resource({}))",
            quoted(&placed)
        )?;
    }
    writeln!(
        project.builder,
        "    {name}.source_set_object_active_state({name}.source_object_active and not {name}.source_return_suppressed)\n    {name}.refresh_configured_participation()\n    register_actor({name}, {}, {}, {})",
        quoted(&format!("res://{path}")),
        quoted(&format!("res://{}", project.level_path("actors"))),
        quoted(&label(&family.name))
    )?;
    if state < 0 {
        project.diagnostic(format!(
            "{}: no initial state; persisted alternatives remain hidden",
            perso.path
        ));
    }
    project.diagnostic(format!("{}: native sampled poses; native translation tracks available; gameplay visibility overrides, root rotation and complete AI control remain unsupported",perso.path));
    Ok(())
}

/// The placed-actor type of a `DesignerValue::ActorArray` (PersoArray) variable.
const PLACED_ACTOR_ARRAY: &str = "Array[Node3D]";

/// Placed-actor parameters: per-instance values of an actor's children exposed
/// as typed exports on its root, so a shared actor scene can be placed with its
/// own designer values, behavior selections and scene references. Each value
/// is forwarded to the child field it stands for; the builder copies the built
/// child values here before grouping.
fn placed_script(
    project: &mut Project,
    source: &mut impl ContentSource,
    perso: &Perso,
    base: &str,
    directory: &str,
) -> Result<Option<String>> {
    let mut fields: Vec<(String, String, String, String)> = Vec::new();
    if let Some(brain) = &perso.brain {
        let model = source.load(&brain.model)?;
        for (i, v) in model.variables.iter().enumerate() {
            // A PersoArray's initial elements are placed actors or null. Godot
            // stores node references only in a typed node array (as NodePaths,
            // nulls kept); an untyped Array would serialize the nodes
            // themselves. The Brain keeps its untyped array, which can also
            // hold object templates at run time.
            let kind = if matches!(v.default, crate::model::ai::DesignerValue::ActorArray(_)) {
                PLACED_ACTOR_ARRAY
            } else {
                super::ai::value_type(&v.default)
            };
            fields.push((
                format!("brain_dsg_{i}"),
                format!("Brain:dsg_{i}"),
                format!(": {kind}"),
                String::new(),
            ));
        }
        for name in ["current_normal", "current_reflex"] {
            fields.push((
                format!("brain_{name}"),
                format!("Brain:{name}"),
                ": int".into(),
                " = -1".into(),
            ));
        }
        for i in 0..model.actor_field_targets().len() {
            fields.push((
                format!("brain_actor_brain_{i}_path"),
                format!("Brain:actor_brain_{i}_path"),
                ": NodePath".into(),
                String::new(),
            ));
        }
        fields.push((
            "brain_main_actor_path".into(),
            "Brain:main_actor_path".into(),
            ": NodePath".into(),
            String::new(),
        ));
    }
    if perso.camera.is_some() {
        fields.push((
            "camera_initial_target_path".into(),
            "SourceCamera:initial_target_path".into(),
            ": NodePath".into(),
            String::new(),
        ));
    }
    if fields.is_empty() {
        return Ok(None);
    }
    let mut script = format!(
        "extends {}\n## Placed-actor parameters. A placed actor stores these per-instance values\n## on its root; each is forwarded to the child field named in PLACED_PARAMETERS.\n## NodePaths are relative to this root.\nconst PLACED_PARAMETERS := {{\n",
        quoted(base)
    );
    for (property, target, _, _) in &fields {
        writeln!(script, "    &{}: ^{},", quoted(property), quoted(target))?;
    }
    script.push_str("}\nvar _placed_parameters_applied := false\n");
    let mut group = "";
    for (property, _, kind, default) in &fields {
        let next = if property.starts_with("brain_") {
            "Brain"
        } else {
            "Camera"
        };
        if next != group {
            group = next;
            let prefix = if group == "Brain" {
                "brain_"
            } else {
                "camera_"
            };
            writeln!(
                script,
                "@export_group({}, {})",
                quoted(group),
                quoted(prefix)
            )?;
        }
        if kind.strip_prefix(": ") == Some(PLACED_ACTOR_ARRAY) {
            writeln!(
                script,
                "@export var {property}{kind}{default}:\n    set(value):\n        {property}.assign(value)\n        _forward_placed_parameter(&{}, {property})",
                quoted(property)
            )?;
            continue;
        }
        writeln!(
            script,
            "@export var {property}{kind}{default}:\n    set(value):\n        {property} = value\n        _forward_placed_parameter(&{}, value)",
            quoted(property)
        )?;
    }
    script.push_str(
        "\nfunc _forward_placed_parameter(property: StringName, value: Variant) -> void:\n    var target: NodePath = PLACED_PARAMETERS[property]\n    var child := get_node_or_null(NodePath(target.get_concatenated_names()))\n    if child == null: return\n    if value is NodePath and not value.is_empty() and not value.is_absolute():\n        value = NodePath(\"..\" if str(value) == \".\" else \"../\" + str(value))\n    var field := target.get_concatenated_subnames()\n    var current: Variant = child.get(field)\n    if value is Array and value.is_typed() and current is Array and not current.is_typed():\n        # The child keeps an untyped array of this root's node references.\n        var elements: Array = []\n        for element in value: elements.append(element if is_instance_valid(element) else null)\n        value = elements\n    child.set(field, value)\n\n# Root values are authoritative: apply them once, before children enter _ready.\nfunc _notification(what: int) -> void:\n    if what == NOTIFICATION_ENTER_TREE and not _placed_parameters_applied:\n        _placed_parameters_applied = true\n        for property in PLACED_PARAMETERS:\n            _forward_placed_parameter(property, get(property))\n",
    );
    let path = format!(
        "{directory}/placed_{}.gd",
        &super::digest(script.as_bytes())[..12]
    );
    if !project.generated.contains(&path) {
        project.write(path.clone(), script.as_bytes())?;
    }
    Ok(Some(format!("res://{path}")))
}

/// A perso's own scene path, for consumers that spawn that specific actor.
pub(super) fn own_scene_path(project: &mut Project, perso: &Perso) -> Result<String> {
    writeln!(
        project.builder,
        "    require_own_actor_scene({})",
        quoted(perso.path.as_str())
    )?;
    Ok(perso_path(project, perso))
}

fn rig_directory(project: &Project, family: &Family, rig_id: &str) -> String {
    project.level_path(&format!(
        "characters/{}__{}/{}",
        label(&family.name),
        &super::digest(family.path.as_str().as_bytes())[..8],
        &rig_id[4..]
    ))
}

fn export_rig(
    project: &mut Project,
    source: &mut impl ContentSource,
    family: &Family,
    configurations: &[Arc<ObjectList>],
    selected: Option<&AssetPath>,
    rig_id: &str,
    written: &mut BTreeSet<AssetPath>,
) -> Result<()> {
    let directory = rig_directory(project, family, rig_id);
    let mut states = Vec::new();
    let mut channels = BTreeSet::new();
    let mut sampled_slots: BTreeMap<u16, BTreeSet<u16>> = BTreeMap::new();
    for state in &family.states {
        let clip = state
            .animation
            .as_ref()
            .map(|r| {
                let value = source.load(r)?;
                value.validate_reference(&r.path)?;
                Ok::<_, anyhow::Error>(value)
            })
            .transpose()?;
        let frames = if let Some(clip) = &clip {
            if clip.morph_count > 0 {
                project.diagnostic(format!(
                    "{}: {} morph payloads remain unprojected",
                    clip.path, clip.morph_count
                ));
            }
            if clip
                .samples
                .iter()
                .any(|s| matches!(s.kind, ChannelKind::Light | ChannelKind::Unknown(_)))
            {
                project.diagnostic(format!(
                    "{}: light/reserved channel transforms retained; payloads not rendered",
                    clip.path
                ));
            }
            animation::bake(clip, source)?
        } else {
            vec![BTreeMap::new()]
        };
        for pose in &frames {
            for (&channel, sample) in pose {
                channels.insert(channel);
                if let Some(slot) = sample.object {
                    sampled_slots.entry(channel).or_default().insert(slot);
                }
            }
        }
        if let Some(reference) = &state.mechanics {
            export_mechanics(project, source, reference, written)?;
        }
        states.push(State {
            state: state.clone(),
            clip,
            frames,
        });
    }
    let mut parts = Vec::new();
    // Resolve/export each original slot once. Every nonempty slot remains
    // available for arbitrary Proc82 permutations, without instantiating it in
    // every channel. Transform/cue channels and animation anchors remain saved.
    const MAX_CONFIGURED_PAYLOADS: usize = 65_536;
    let payload_count = configurations.iter().try_fold(0usize, |total, config| {
        let nonempty = config
            .all_parts()
            .filter(|part| !sampled_slots.is_empty() && part.kind != ObjectPartKind::Absent)
            .count();
        total.checked_add(nonempty)
    });
    let payload_count = payload_count
        .ok_or_else(|| anyhow::anyhow!("{} configured payload count overflow", family.path))?;
    ensure!(
        payload_count <= MAX_CONFIGURED_PAYLOADS,
        "{} needs {payload_count} unique native configured payloads; supported rig budget is {MAX_CONFIGURED_PAYLOADS}",
        family.path
    );
    let selected_config = configurations
        .iter()
        .find(|config| selected == Some(&config.path));
    let initial_payload_count = sampled_slots
        .values()
        .try_fold(0usize, |total, slots| {
            let count = slots
                .iter()
                .filter(|&&slot| {
                    selected_config.is_some_and(|config| {
                        config
                            .parts
                            .get(usize::from(slot))
                            .is_some_and(|part| part.kind != ObjectPartKind::Absent)
                    })
                })
                .count();
            total.checked_add(count)
        })
        .context("initial native payload count overflow")?;
    ensure!(
        initial_payload_count <= MAX_CONFIGURED_PAYLOADS,
        "{} needs {initial_payload_count} initially selected native payloads; supported rig budget is {MAX_CONFIGURED_PAYLOADS}",
        family.path
    );
    for config in configurations {
        export_configuration(project, config)?;
        if sampled_slots.is_empty() {
            continue;
        }
        for (restored, table) in [
            (false, Some(&config.parts)),
            (true, config.reset_parts.as_ref()),
        ] {
            let Some(table) = table else {
                continue;
            };
            for (slot, part) in table.iter().enumerate() {
                if part.kind == ObjectPartKind::Absent {
                    continue;
                }
                let physical_contact = if let Some(reference) = &part.instance {
                    let instance = source.load(reference)?;
                    let collision = crate::model::collision::Collision {
                        path: instance.model.path.clone(),
                        geometry: crate::model::collision::CollisionGeometry::Model(
                            instance.model.clone(),
                        ),
                    };
                    Some((collision.resolve(source)?, instance.transforms.clone()))
                } else {
                    None
                };
                let instance = if let Some(reference) = &part.instance {
                    let instance = source.load(reference)?;
                    instance.validate_reference(&reference.path)?;
                    let model = source.load(&instance.model)?;
                    if written.insert(instance.path.clone()) {
                        super::export::export_instance(
                            project, source, &model, &instance, written,
                        )?;
                    }
                    Some(format!(
                        "res://{}",
                        disk_path(&project.selection, &instance.path, "tscn")
                    ))
                } else {
                    None
                };
                let action = if let Some(reference) = &part.action {
                    export_action(project, source, reference, written)?;
                    Some(format!(
                        "res://{}",
                        disk_path(&project.selection, &reference.path, "tres")
                    ))
                } else {
                    None
                };
                let payload = Part {
                    slot: slot.try_into()?,
                    restored,
                    instance,
                    physical_contact,
                    action,
                    scale: part.scale,
                    configuration: config.path.to_string(),
                    selected: selected == Some(&config.path),
                };
                export_payload(project, source, &payload)?;
                parts.push(payload);
            }
            export_bank_catalog(project, config, restored)?;
        }
    }
    ensure!(
        parts.len() == payload_count,
        "{} generated configured payload count differs from its checked budget",
        family.path
    );
    let mut libraries = Vec::new();
    for restored in [false, true] {
        if restored && !configurations.iter().any(|c| c.reset_parts.is_some()) {
            continue;
        }
        let library_id = format!(
            "library_{rig_id}_{}",
            if restored { "restored" } else { "normal" }
        );
        writeln!(
            project.builder,
            "    var {library_id} = AnimationLibrary.new()"
        )?;
        for state in &states {
            let name = format!("state_{}", state.state.id);
            let input = format!(
                "build_inputs/{directory}/{}{name}.tres",
                if restored { "restored/" } else { "" }
            );
            export_animation(
                project,
                source,
                state,
                &channels,
                &sampled_slots,
                configurations.iter().any(|c| c.reset_parts.is_some()),
                restored,
                &input,
                written,
            )?;
            writeln!(
                project.builder,
                "    if not add_embedded_animation({library_id}, {}, {}):\n        quit(1)\n        return",
                quoted(&name),
                quoted(&format!("res://{input}")),
            )?;
        }
        let path = format!(
            "{directory}/{}animations.res",
            if restored { "restored/" } else { "" }
        );
        project.reserve(&path)?;
        writeln!(
            project.builder,
            "    if not save_binary_resource({library_id}, {}, {}):\n        quit(1)\n        return",
            quoted(&format!("res://{path}")),
            quoted(&super::engine::resource_uid(&path)),
        )?;
        libraries.push((restored, path));
    }
    let controller = format!("{directory}/actions.gd");
    project.write(
        controller.clone(),
        super::action::compile(family)?.as_bytes(),
    )?;
    let mut function = format!(
        "\nfunc {rig_id}(script: Script) -> Node3D:\n    var actor = CharacterBody3D.new()\n    actor.set_script(script)\n    actor.set_meta(\"source_family\", {})\n    actor.collision_layer = 0\n    actor.collision_mask = 1\n    var motion = Node3D.new()\n    motion.name = \"RootMotion\"\n    actor.add_child(motion)\n    motion.owner = actor\n    var channels = Node3D.new()\n    channels.name = \"Channels\"\n    actor.add_child(channels)\n    channels.owner = actor\n",
        quoted(family.path.as_str())
    );
    for channel in &channels {
        writeln!(
            function,
            "    var c_{channel} = Node3D.new()\n    c_{channel}.set_script(native_resource(\"res://addons/astrolabe/character/channel.gd\"))\n    c_{channel}.name = \"channel_{channel}\"\n    channels.add_child(c_{channel})\n    c_{channel}.owner = actor\n    c_{channel}.set_meta(\"source_channel\", {})\n    c_{channel}.set_meta(\"source_channel_occurrence\", {})",
            channel % 256,
            channel / 256
        )?;
    }
    // Saved banks own a channel-local warm cache. Their immutable native scene
    // catalogues are shared across actors/channels. Newly needed payloads enter
    // these disabled banks before rendering state or contact is enabled.
    for config in configurations {
        let identity = &super::digest(config.path.as_str().as_bytes())[..12];
        for &channel in sampled_slots.keys() {
            for (restored, table) in [
                (false, Some(&config.parts)),
                (true, config.reset_parts.as_ref()),
            ] {
                let Some(table) = table else { continue };
                let empty_slots = table
                    .iter()
                    .enumerate()
                    .filter(|(_, part)| part.kind == ObjectPartKind::Absent)
                    .map(|(slot, _)| slot.to_string())
                    .collect::<Vec<_>>()
                    .join(",");
                let bank = format!(
                    "bank_{identity}_{}",
                    if restored { "reset" } else { "normal" }
                );
                let catalog = export_bank_catalog(project, config, restored)?;
                writeln!(
                    function,
                    "    var {bank}_{channel} = Node3D.new()\n    {bank}_{channel}.set_script(native_resource(\"res://addons/astrolabe/character/configured_bank.gd\"))\n    {bank}_{channel}.name = {}\n    {bank}_{channel}.catalog = native_resource({})\n    {bank}_{channel}.visible = false\n    {bank}_{channel}.process_mode = Node.PROCESS_MODE_DISABLED\n    {bank}_{channel}.top_level = true\n    {bank}_{channel}.set_meta(\"source_configuration\", {})\n    {bank}_{channel}.set_meta(\"source_restored\", {})\n    {bank}_{channel}.set_meta(\"empty_payload_slots\", PackedInt32Array([{empty_slots}]))\n    c_{channel}.add_child({bank}_{channel})\n    {bank}_{channel}.owner = actor",
                    quoted(&bank),
                    quoted(&catalog),
                    quoted(config.path.as_str()),
                    restored
                )?;
            }
        }
    }
    let mut anchors = BTreeMap::new();
    let has_restored = configurations.iter().any(|c| c.reset_parts.is_some());
    for (&channel, slots) in &sampled_slots {
        for restored in [false, true] {
            if restored && !has_restored {
                continue;
            }
            for &slot in slots {
                let name = format!("{}part_{slot}", if restored { "reset_" } else { "" });
                let key = format!("Channels/channel_{channel}/{name}");
                let anchor = anchors.len();
                anchors.insert(key, anchor);
                writeln!(
                    function,
                    "    var part_{anchor} = Node3D.new()\n    part_{anchor}.set_script(native_resource(\"res://addons/astrolabe/character/configured_slot.gd\"))\n    part_{anchor}.name = {}\n    c_{channel}.add_child(part_{anchor})\n    part_{anchor}.owner = actor\n    part_{anchor}.visible = false\n    part_{anchor}.process_mode = Node.PROCESS_MODE_DISABLED\n    part_{anchor}.top_level = true\n    part_{anchor}.set_meta(\"configuration_slot\", {slot})",
                    quoted(&name)
                )?;
            }
        }
    }
    // Keep the complete initially selected normal configuration at every
    // sampled anchor, so native editor seeking never requires runtime setup.
    // Other original slots exist as native scene resources, not parked nodes.
    for (i, part) in parts
        .iter()
        .enumerate()
        .filter(|(_, part)| part.selected && !part.restored)
    {
        let identity = &super::digest(part.configuration.as_bytes())[..12];
        for &channel in sampled_slots.keys() {
            let Some(anchor) = anchors.get(&part.node(channel)) else {
                continue;
            };
            let path = payload_path(project, &part.configuration, false, part.slot);
            writeln!(
                function,
                "    var payload_{i}_{channel} = native_resource({}).instantiate()\n    payload_{i}_{channel}.set_meta(\"source_configuration_bank\", NodePath({}))\n    part_{anchor}.add_child(payload_{i}_{channel})\n    payload_{i}_{channel}.owner = actor",
                quoted(&format!("res://{path}")),
                quoted(&format!(
                    "Channels/channel_{channel}/bank_{identity}_normal"
                ))
            )?;
        }
    }
    writeln!(
        function,
        "    var player = AnimationPlayer.new()\n    player.name = \"AnimationPlayer\"\n    player.root_motion_track = ^\"RootMotion\"\n    player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL\n    player.callback_mode_method = AnimationMixer.ANIMATION_CALLBACK_MODE_METHOD_IMMEDIATE\n    actor.add_child(player)\n    player.owner = actor"
    )?;
    for (restored, path) in libraries {
        writeln!(
            function,
            "    player.add_animation_library({}, native_resource({}))",
            quoted(if restored { "restored" } else { "" }),
            quoted(&format!("res://{path}"))
        )?;
    }
    // The emitter operates on native waveform resources; no audio voices exist before cues.
    writeln!(
        function,
        "    var sound = Node3D.new()\n    sound.name = \"SoundEmitter\"\n    sound.set_script(native_resource(\"res://addons/astrolabe/audio/emitter.gd\"))\n    actor.add_child(sound)\n    sound.owner = actor"
    )?;
    bounds(project, source, family, &mut function)?;
    function.push_str("    return actor\n");
    project.builder_functions.push_str(&function);
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn export_animation(
    project: &mut Project,
    source: &mut impl ContentSource,
    state: &State,
    channels: &BTreeSet<u16>,
    sampled_slots: &BTreeMap<u16, BTreeSet<u16>>,
    _has_restored: bool,
    restored: bool,
    input: &str,
    written: &mut BTreeSet<AssetPath>,
) -> Result<()> {
    let fps = state.state.speed;
    let frames = &state.frames;
    let mut anim = NativeAnimation::new(
        &format!("state_{}", state.state.id),
        frames.len() as f64 / f64::from(fps.max(1)),
        fps,
        frames.len(),
        fps > 0,
    );
    let mut links = String::new();
    anim.values(".:current_state", [state.state.id.to_string()], fps)?;
    let mechanics = if let Some(reference) = &state.state.mechanics {
        writeln!(
            links,
            "[ext_resource type=\"Resource\" path={} id=\"mechanics\"]",
            quoted(&format!(
                "res://{}",
                disk_path(&project.selection, &reference.path, "tres")
            ))
        )?;
        "ExtResource(\"mechanics\")"
    } else {
        "null"
    };
    anim.values(".:current_mechanics", [mechanics.into()], fps)?;
    // An explicitly absent state identity card schedules no position update.
    // The source camera still consumes the actor's existing position history.
    anim.values(
        ".:source_camera_retains_position_history",
        [state.state.mechanics.is_none().to_string()],
        fps,
    )?;
    for channel in channels {
        anim.continuous_values(
            &format!("Channels/channel_{channel}:sample_visibility"),
            frames.iter().map(|f| {
                f.get(channel)
                    .and_then(|sample| sample.default_visibility)
                    .map_or(-1, i32::from)
                    .to_string()
            }),
            fps,
        )?;
        anim.values(
            &format!("Channels/channel_{channel}:transform"),
            frames.iter().map(|f| {
                animation::affine(
                    &f.get(channel)
                        .map_or_else(Default::default, |s| s.transform.clone()),
                )
            }),
            fps,
        )?;
    }
    // One active-part key pair per channel selects among its sampled anchors.
    // Normal libraries select plain anchors and restored libraries reset_
    // anchors, without rebuilding content on selection changes.
    for &channel in sampled_slots.keys() {
        let active = |f: &BTreeMap<u16, Pose>| {
            f.get(&channel).and_then(|s| {
                s.object.map(|slot| {
                    (
                        format!("{}part_{slot}", if restored { "reset_" } else { "" }),
                        s.opacity,
                    )
                })
            })
        };
        anim.values(
            &format!("Channels/channel_{channel}:active_part"),
            frames
                .iter()
                .map(|f| format!("&{}", quoted(&active(f).map_or(String::new(), |a| a.0)))),
            fps,
        )?;
        anim.values(
            &format!("Channels/channel_{channel}:active_opacity"),
            frames
                .iter()
                .map(|f| active(f).map_or(0, |a| i32::from(a.1)).to_string()),
            fps,
        )?;
    }
    if let Some(clip) = &state.clip {
        anim.root_translation(clip, fps)?;
        anim.root_rotation(clip, fps)?;
        writeln!(
            anim.text,
            "metadata/source_animation = {}\nmetadata/source_state_next = {}",
            quoted(clip.path.as_str()),
            state.state.next.map_or(-1, i64::from)
        )?;
        let mut groups: BTreeMap<u8, Vec<(usize, &AnimationCue)>> = BTreeMap::new();
        for (i, cue) in clip.cues.iter().enumerate() {
            export_action(project, source, &cue.action, written)?;
            writeln!(
                links,
                "[ext_resource type=\"Resource\" path={} id=\"cue_{i}\"]",
                quoted(&format!(
                    "res://{}",
                    disk_path(&project.selection, &cue.action.path, "tres")
                ))
            )?;
            groups.entry(cue.frame).or_default().push((i, cue));
        }
        let mut keys = Vec::new();
        for (frame, cues) in groups {
            let channel_paths = cues
                .iter()
                .map(|(_, cue)| {
                    let samples = &clip.frames[usize::from(frame)].samples;
                    let column = usize::from(cue.channel);
                    let id = clip.samples[samples[column] as usize].channel;
                    id.map_or_else(
                        || quoted(""),
                        |id| {
                            let occurrence = samples[..column]
                                .iter()
                                .filter(|&&index| clip.samples[index as usize].channel == Some(id))
                                .count();
                            quoted(&format!(
                                "Channels/channel_{}",
                                usize::from(id) + 256 * occurrence
                            ))
                        },
                    )
                })
                .collect::<Vec<_>>()
                .join(",");
            keys.push((f64::from(frame)/f64::from(fps.max(1)),format!("{{\"method\": &\"_cues\", \"args\": [{frame}, PackedInt32Array({}), PackedInt32Array({}), [{}], PackedStringArray({channel_paths})]}}",cues.iter().map(|(_,c)|c.channel.to_string()).collect::<Vec<_>>().join(","),cues.iter().map(|(_,c)|c.configuration_slot.to_string()).collect::<Vec<_>>().join(","),cues.iter().map(|(i,_)|format!("ExtResource(\"cue_{i}\")")).collect::<Vec<_>>().join(","))));
        }
        let releases_object = clip
            .cues
            .iter()
            .map(|cue| source.load(&cue.action))
            .collect::<Result<Vec<_>>>()?
            .iter()
            .any(|action| matches!(action.operation, AnimationOperation::Attachment { .. }));
        writeln!(
            anim.text,
            "metadata/releases_generated_object = {releases_object}"
        )?;
        anim.methods(keys)?;
    }
    project.write_build_input(
        input,
        format!(
            "[gd_resource type=\"Animation\" load_steps={} format=3]\n\n{links}\n{}",
            links.lines().count() + 1,
            anim.text
        )
        .as_bytes(),
    )?;
    Ok(())
}

fn export_action(
    project: &mut Project,
    source: &mut impl ContentSource,
    reference: &AssetRef<AnimationAction>,
    written: &mut BTreeSet<AssetPath>,
) -> Result<()> {
    if !written.insert(reference.path.clone()) {
        return Ok(());
    }
    let action = source.load(reference)?;
    action.validate_reference(&reference.path)?;
    action.validate()?;
    let mut links = String::new();
    let mut sound = "null";
    let (kind, command) = match &action.operation {
        AnimationOperation::Sound { event } => {
            if let Some(event) = event {
                let path = super::sound::export_event(project, source, event, written)?;
                writeln!(
                    links,
                    "[ext_resource type=\"Resource\" path={} id=\"sound\"]",
                    quoted(&path)
                )?;
                sound = "ExtResource(\"sound\")";
            }
            ("sound", 0)
        }
        AnimationOperation::Mechanics { command } => ("mechanics", *command),
        AnimationOperation::Attachment { value } => ("attachment", *value),
        AnimationOperation::AttachmentControl { command } => ("attachment_control", *command),
        AnimationOperation::Camera { command } => ("camera", *command),
        AnimationOperation::Unknown { kind, .. } => ("unknown", u32::from(*kind)),
    };
    if kind != "sound" && kind != "attachment" {
        project.diagnostic(format!(
            "{}: native timed cue signal; {kind} operation is not executed",
            action.path
        ));
    }
    project.write(disk_path(&project.selection,&action.path,"tres"),format!("[gd_resource type=\"Resource\" load_steps={} format=3]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/character/cue.gd\" id=\"script\"]\n{links}\n[resource]\nscript = ExtResource(\"script\")\nsource_action = {}\nkind = &{}\ncommand = {command}\nsound = {sound}\n",links.lines().count()+2,quoted(action.path.as_str()),quoted(kind)).as_bytes())
}

fn export_mechanics(
    project: &mut Project,
    source: &mut impl ContentSource,
    reference: &AssetRef<Mechanics>,
    written: &mut BTreeSet<AssetPath>,
) -> Result<()> {
    if !written.insert(reference.path.clone()) {
        return Ok(());
    }
    let value = source.load(reference)?;
    value.validate_reference(&reference.path)?;
    value.validate()?;
    let mut text = String::from(
        "[gd_resource type=\"Resource\" load_steps=2 format=3]\n[ext_resource type=\"Script\" path=\"res://addons/astrolabe/character/mechanics.gd\" id=\"script\"]\n\n[resource]\nscript = ExtResource(\"script\")\n",
    );
    // The source table has an update/control pair per identity-card kind.
    // Walk 0/4 and Mass9 publish post-contact velocity and position. Type3
    // publishes its committed frame displacement. These native bindings do
    // not infer unknown card fields or reconstruct the source dynamics block.
    let (camera_position_source, camera_velocity_source) = match &value.data {
        MechanicsData::Character { mode: 0 | 4, .. } | MechanicsData::Mass { .. } => {
            ("post_contact_position", "post_contact_velocity")
        }
        MechanicsData::Unresolved { kind: 3, .. } => {
            ("camera_frame_position", "camera_frame_displacement")
        }
        _ => ("", ""),
    };
    writeln!(
        text,
        "camera_position_source = &{}\ncamera_velocity_source = &{}",
        quoted(camera_position_source),
        quoted(camera_velocity_source)
    )?;
    match &value.data {
        MechanicsData::Mass { mass } => writeln!(text, "mode = 9\nmass = {mass}")?,
        MechanicsData::Character { mode, settings } => {
            writeln!(text, "mode = {mode}")?;
            // Named numeric target properties, not a runtime source-card decoder.
            let values = serde_json::to_value(settings)?;
            for (key, value) in values.as_object().unwrap() {
                if value.is_number() {
                    if [
                        "fsl_available",
                        "orientation_free",
                        "dt_forced",
                        "against_wall",
                    ]
                    .contains(&key.as_str())
                    {
                        writeln!(text, "{key} = {}", value.as_u64().unwrap() != 0)?;
                    } else {
                        writeln!(text, "{key} = {value}")?;
                    }
                }
            }
        }
        MechanicsData::Unresolved { kind, .. } => {
            writeln!(text, "mode = {kind}")?;
            project.diagnostic(format!(
                "{}: unresolved mechanics card {kind}; values remain in Rete",
                value.path
            ));
        }
    }
    project.diagnostic(format!(
        "{}: typed mechanics parameters; original dynamics simulation remains unsupported",
        value.path
    ));
    project.write(
        disk_path(&project.selection, &value.path, "tres"),
        text.as_bytes(),
    )
}

fn bounds(
    project: &mut Project,
    source: &mut impl ContentSource,
    family: &Family,
    code: &mut String,
) -> Result<()> {
    let Some(reference) = &family.bounding_geometry else {
        return Ok(());
    };
    let geometry = source.load(reference)?;
    geometry.validate_reference(&reference.path)?;
    let geometry = geometry.resolve(source)?;
    code.push_str("    var bounds = Node3D.new()\n    bounds.name = \"FamilyBounds\"\n    bounds.visible = false\n    actor.add_child(bounds)\n    bounds.owner = actor\n    var bounds_material = StandardMaterial3D.new()\n    bounds_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED\n    bounds_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA\n    bounds_material.albedo_color = Color(0.1, 1.0, 0.4, 0.18)\n    bounds_material.cull_mode = BaseMaterial3D.CULL_DISABLED\n");
    let mut i = 0;
    for element in &geometry.elements {
        let mut shapes = Vec::new();
        match element {
            crate::model::collision::CollisionElement::Spheres(spheres) => {
                for s in spheres {
                    if s.radius > 0. {
                        shapes.push((
                            "SphereMesh.new()".to_string(),
                            format!(
                                "    bound_{i}_mesh.radius = {}\n    bound_{i}_mesh.height = {}\n",
                                s.radius,
                                2. * s.radius
                            ),
                            vector(geometry.positions[s.center as usize]),
                        ));
                        i += 1;
                    }
                }
            }
            crate::model::collision::CollisionElement::Boxes(boxes) => {
                for b in boxes {
                    let a = vector(geometry.positions[b.min as usize]);
                    let b = vector(geometry.positions[b.max as usize]);
                    shapes.push((
                        "BoxMesh.new()".into(),
                        format!(
                            "    bound_{i}_mesh.size = {}\n",
                            vec3(std::array::from_fn(|c| (b[c] - a[c]).abs()))
                        ),
                        std::array::from_fn(|c| (a[c] + b[c]) * 0.5),
                    ));
                    i += 1;
                }
            }
            _ => project.diagnostic(format!(
                "{}: triangle family bounds have no debug primitive projection",
                reference.path
            )),
        }
        let start = i - shapes.len();
        for (i, (mesh, properties, position)) in (start..).zip(shapes) {
            writeln!(
                code,
                "    var bound_{i} = MeshInstance3D.new()\n    bound_{i}.name = \"Bound_{i}\"\n    var bound_{i}_mesh = {mesh}\n{properties}    bound_{i}.mesh = bound_{i}_mesh\n    bound_{i}.material_override = bounds_material\n    bound_{i}.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF\n    bound_{i}.position = {}\n    bound_{i}.set_meta(\"family_bounds_debug\", true)\n    bounds.add_child(bound_{i})\n    bound_{i}.owner = actor",
                vec3(position)
            )?;
        }
    }
    Ok(())
}
impl Project {
    pub(super) fn character_node(
        &mut self,
        source: &mut impl ContentSource,
        reference: &AssetRef<Perso>,
        parent: &str,
        owner: &str,
    ) -> Result<()> {
        let perso = source.load(reference)?;
        perso.validate_reference(&reference.path)?;
        ensure!(
            self.actors.contains(perso.path.as_str()),
            "missing character scene"
        );
        writeln!(
            self.builder,
            "    var {parent}_character = instance_actor({})\n    {parent}.add_child({parent}_character)\n    {parent}_character.owner = {owner}",
            quoted(perso.path.as_str())
        )?;
        Ok(())
    }
}
