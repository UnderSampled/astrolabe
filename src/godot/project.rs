//! Staged project construction, engine validation, and publication.
use super::engine::{normalize_native, resource_uid};
use super::{Manifest, quoted, run_godot};
use crate::{
    files::write_replace,
    model::{AssetPath, Selection},
};
use anyhow::{Context, Result, ensure};
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt::Write as _,
    fs,
    path::{Component, Path, PathBuf},
    time::Duration,
};

/// One supplied source mip level, RGBA8, kept until its DDS chain is written.
#[derive(Clone, Debug, Eq, PartialEq)]
pub(super) struct TextureMipInput {
    pub(super) width: u32,
    pub(super) height: u32,
    pub(super) rgba: Vec<u8>,
}
/// A fresh staging project keeps failed conversion from damaging an existing project.
pub struct Project {
    pub(super) dialogue_resources: Vec<String>,
    /// The exact emitted font bodies, checked independently of whole-level setup.
    pub(super) dialogue_font_checks: Vec<String>,
    pub(super) has_level_scene: bool,
    pub(super) scene_fog: Option<Option<crate::model::environment::Fog>>,
    pub(super) scene_fog_conflict: bool,
    pub(super) scene_ambient: Option<[f32; 3]>,
    pub(super) output: PathBuf,
    pub(super) stage: tempfile::TempDir,
    pub(super) selection: Selection,
    pub(super) builder: String,
    pub(super) builder_functions: String,
    pub(super) character_rigs: BTreeSet<String>,
    /// Source persos registered with the builder's placed-actor grouping.
    pub(super) actors: BTreeSet<String>,
    pub(super) scene: String,
    pub(super) preview_instances: Vec<String>,
    pub(super) instance_count: usize,
    pub(super) meshes: BTreeSet<AssetPath>,
    pub(super) sound_count: usize,
    pub(super) texture_count: usize,
    /// Derived PNGs, emitted only when a material enables the source color key.
    pub(super) texture_color_keys: BTreeMap<AssetPath, Option<Vec<u8>>>,
    /// Exact source mip images for native ImageTexture projection.
    pub(super) texture_mip_sources: BTreeMap<AssetPath, Vec<TextureMipInput>>,
    /// Source color-keyed mip images, keyed by source texture identity.
    pub(super) texture_color_key_mip_sources: BTreeMap<AssetPath, Vec<TextureMipInput>>,
    /// DDS mip chains already registered in the staged manifest.
    pub(super) texture_mip_resources: BTreeMap<(AssetPath, bool), String>,
    pub(super) generated: BTreeSet<String>,
    pub(super) diagnostics: Vec<String>,
}
impl Project {
    pub fn new(output: impl Into<PathBuf>, selection: Selection) -> Result<Self> {
        let output = output.into();
        let stage = tempfile::tempdir()?;
        super::support::stage(stage.path(), &output)?;
        Ok(Self {
            dialogue_resources: Vec::new(),
            dialogue_font_checks: Vec::new(),
            has_level_scene: false,
            scene_ambient: None,
            scene_fog: None,
            scene_fog_conflict: false,
            output,
            stage,
            selection,
            builder: include_str!("scripts/build.gd").into(),
            builder_functions: String::new(),
            character_rigs: BTreeSet::new(),
            actors: BTreeSet::new(),
            scene: String::new(),
            preview_instances: Vec::new(),
            instance_count: 0,
            meshes: BTreeSet::new(),
            sound_count: 0,
            texture_count: 0,
            texture_color_keys: BTreeMap::new(),
            texture_mip_sources: BTreeMap::new(),
            texture_color_key_mip_sources: BTreeMap::new(),
            texture_mip_resources: BTreeMap::new(),
            generated: BTreeSet::new(),
            diagnostics: Vec::new(),
        })
    }
    pub(super) fn level_path(&self, file: &str) -> String {
        format!("generated/hype/levels/{}/{file}", self.selection.level)
    }
    /// Reserve every output before either Rust or Godot writes it. This also
    /// creates directories for instance scenes that share a mesh elsewhere.
    pub(super) fn reserve(&mut self, path: &str) -> Result<()> {
        ensure!(
            self.generated.insert(path.to_owned()),
            "duplicate Godot output {path}"
        );
        let full = self.stage.path().join(path);
        fs::create_dir_all(full.parent().expect("generated file has a parent"))?;
        Ok(())
    }
    pub(super) fn write(&mut self, path: String, bytes: &[u8]) -> Result<()> {
        self.reserve(&path)?;
        write_replace(&self.stage.path().join(path), bytes)
    }
    /// Private input for conversion-time builders, never a published asset.
    pub(super) fn write_build_input(&self, path: &str, bytes: &[u8]) -> Result<()> {
        ensure!(
            path.starts_with("build_inputs/")
                && Path::new(path)
                    .components()
                    .all(|part| matches!(part, Component::Normal(_))),
            "invalid build input path"
        );
        let full = self.stage.path().join(path);
        fs::create_dir_all(full.parent().expect("build input has a parent"))?;
        write_replace(&full, bytes)
    }
    pub fn diagnostic(&mut self, note: impl Into<String>) {
        self.diagnostics.push(note.into());
    }
    /// Build and validate native Godot resources, then publish only generated files.
    pub fn finish(mut self, godot: &str) -> Result<Manifest> {
        let import_timeout = import_deadline(self.generated.len());
        eprintln!(
            "Godot import allowance {}s for {} declared outputs ({})",
            import_timeout.as_secs(),
            self.generated.len(),
            self.selection.level
        );
        let version = run_godot(
            godot,
            self.stage.path(),
            &["--version"],
            Duration::from_secs(10),
        )?
        .trim()
        .to_string();
        ensure!(
            version.starts_with("4."),
            "Godot 4 required, found {version}"
        );
        let mut preview = format!(
            "[gd_scene load_steps={} format=3]\n\n{}\n",
            self.scene.lines().count() + 3,
            self.scene
        );
        writeln!(
            preview,
            "[ext_resource type=\"Script\" path={} id=\"preview\"]\n",
            quoted(&format!("res://{}", self.level_path("preview.gd")))
        )?;
        preview.push_str(
            r#"[sub_resource type="Environment" id="environment"]
background_mode = 1
background_color = Color(0.08, 0.1, 0.14, 1)
ambient_light_source = 3
ambient_light_color = Color(1, 1, 1, 1)
ambient_light_energy = 0.7

[node name="AstrolabePreview" type="Node3D"]
script = ExtResource("preview")
PREVIEW_ASSETS
[node name="Environment" type="WorldEnvironment" parent="."]
environment = SubResource("environment")
"#,
        );
        if let Some(color) = self.scene_ambient {
            preview = preview
                .replace(
                    "ambient_light_color = Color(1, 1, 1, 1)",
                    &format!(
                        "ambient_light_color = Color({}, {}, {}, 1)",
                        color[0].clamp(0., 1.),
                        color[1].clamp(0., 1.),
                        color[2].clamp(0., 1.)
                    ),
                )
                .replace("ambient_light_energy = 0.7", "ambient_light_energy = 1.0");
        }
        if !self.scene_fog_conflict
            && let Some(Some(fog)) = &self.scene_fog
        {
            preview = preview.replace(
                "ambient_light_source = 3",
                &format!(
                    "{}ambient_light_source = 3",
                    super::environment::preview_properties(fog)
                ),
            );
        }
        if self.has_level_scene {
            preview = preview.replace("[node name=\"Environment\" type=\"WorldEnvironment\" parent=\".\"]\nenvironment = SubResource(\"environment\")\n", "");
        }
        for (n, id) in self.preview_instances.iter().enumerate() {
            writeln!(
                preview,
                "\n[node name=\"Model{n}\" parent=\".\" instance=ExtResource(\"{id}\")]"
            )?;
        }
        let texture_paths = self
            .generated
            .iter()
            .filter(|p| p.ends_with(".png"))
            .map(|p| quoted(&format!("res://{p}")))
            .collect::<Vec<_>>();
        let sound_paths = self
            .generated
            .iter()
            .filter_map(|p| p.strip_suffix(".wav"))
            .map(|p| quoted(&format!("res://{p}.tres")))
            .collect::<Vec<_>>();
        preview = preview.replace(
            "PREVIEW_ASSETS",
            &format!(
                "textures = PackedStringArray({})\nsounds = PackedStringArray({})\n",
                texture_paths.join(", "),
                sound_paths.join(", ")
            ),
        );
        self.write(self.level_path("preview.gd"), include_bytes!("preview.gd"))?;
        // Camera belongs to the development harness and is positioned after the scene loads.

        fs::create_dir_all(self.stage.path().join(self.level_path("")))?;
        // The editor resolves main_scene during its first import, before native meshes exist.
        write_replace(
            &self.stage.path().join(self.level_path("preview.tscn")),
            b"[gd_scene format=3]\n\n[node name=\"Loading\" type=\"Node3D\"]\n",
        )?;
        let mut script_checks = String::new();
        for (i, path) in self
            .generated
            .iter()
            .filter(|p| p.ends_with(".gd"))
            .enumerate()
        {
            writeln!(
                script_checks,
                "    var checked_script_{i} = load({}) as Script\n    if checked_script_{i} == null or not checked_script_{i}.can_instantiate():\n        push_error(\"Generated script failed compilation: {path}\")\n        quit(1)\n        return",
                quoted(&format!("res://{path}")),
            )?;
        }
        // Check scripts before building any dependent native resource. A failed
        // load must not leave the builder traversing thousands of scene nodes.
        let marker = "func build():\n";
        let start = self
            .builder
            .find(marker)
            .expect("maintained builder template has build function")
            + marker.len();
        self.builder.insert_str(start, &script_checks);
        self.builder.push_str(&format!(
            r#"    evidence["actor_scenes"] = finish_actors()
    free_actor_trees()
    var file = FileAccess.open({}, FileAccess.WRITE)
    file.store_string(JSON.stringify(evidence, "  "))
    file.close()
    quit(0)
"#,
            quoted(&format!("res://{}", self.level_path("validation.json")))
        ));
        self.builder.push_str(&self.builder_functions);
        write_replace(&self.stage.path().join("build.gd"), self.builder.as_bytes())?;
        // Script identity belongs to the exporter, not a random import cache.
        let scripts = self
            .generated
            .iter()
            .filter(|p| p.ends_with(".gd"))
            .cloned()
            .collect::<Vec<_>>();
        for path in scripts {
            self.write(
                format!("{path}.uid"),
                format!("{}\n", resource_uid(&path)).as_bytes(),
            )?;
        }
        if !self.dialogue_font_checks.is_empty() {
            // A whole-level builder can be megabytes long. Check only the exact
            // emitted font bodies here; ordinary import/build validates the full
            // builder and native resources under their own conversion budgets.
            let preflight = tempfile::tempdir()?;
            write_replace(
                &preflight.path().join("project.godot"),
                b"config_version=5\n",
            )?;
            let mut script = String::from("extends SceneTree\n");
            for (index, body) in self.dialogue_font_checks.iter().enumerate() {
                writeln!(script, "\nfunc check_font_{index}():\n{body}")?;
            }
            write_replace(&preflight.path().join("font-check.gd"), script.as_bytes())?;
            let log = preflight.path().join("font-parser.log");
            run_godot(
                godot,
                preflight.path(),
                &[
                    "--headless",
                    "--log-file",
                    log.to_str().context("non-UTF-8 font parser log path")?,
                    "--check-only",
                    "--script",
                    "res://font-check.gd",
                ],
                Duration::from_secs(10),
            )
            .context("generated dialogue font syntax preflight")?;
            ensure!(
                fs::metadata(&log)?.len() <= 1024 * 1024,
                "font parser log exceeded 1MiB diagnostic limit"
            );
            let diagnostics = fs::read_to_string(&log)?;
            ensure!(
                !diagnostics.contains("SCRIPT ERROR:") && !diagnostics.contains("ERROR:"),
                "font parser log reported errors: {diagnostics}"
            );
        }
        run_godot(
            godot,
            self.stage.path(),
            &["--headless", "--import"],
            import_timeout,
        )?;
        // The first import needs the placeholder; the builder can inspect the
        // real preview once it has saved all referenced native scenes.
        self.write(self.level_path("preview.tscn"), preview.as_bytes())?;
        let build_result = run_godot(
            godot,
            self.stage.path(),
            &["--headless", "--script", "res://build.gd"],
            // Whole levels build native meshes, animations and scenes here.
            // Dense animations are also converted to binary resources.
            build_deadline(self.generated.len()),
        );
        if let Err(error) = build_result {
            if let Some(diagnostic_path) = std::env::var_os("ASTROLABE_FAILED_BUILD_SCRIPT") {
                let _ = fs::copy(
                    self.stage.path().join("build.gd"),
                    Path::new(&diagnostic_path),
                );
                // Explicit diagnostic capture also keeps the generated inputs
                // and import cache available for static failure inspection.
                let retained = self.stage.keep();
                let _ = fs::write(
                    Path::new(&diagnostic_path).with_extension("stage-path"),
                    format!("{}\n", retained.display()),
                );
                return Err(error.context(format!(
                    "native build staging retained at {}",
                    retained.display()
                )));
            }
            return Err(error);
        }
        self.reserve(&self.level_path("validation.json"))?;
        // Placed-actor scenes are grouped by the builder from their finished
        // native trees; it reports every scene file it saved.
        let evidence: serde_json::Value = serde_json::from_slice(&fs::read(
            self.stage.path().join(self.level_path("validation.json")),
        )?)?;
        for path in evidence["actor_scenes"]
            .as_array()
            .context("builder evidence lacks actor scenes")?
        {
            let path = path.as_str().context("actor scene path")?.to_owned();
            ensure!(
                path.starts_with(&self.level_path("")),
                "actor scene outside level: {path}"
            );
            self.reserve(&path)?;
        }
        // Preserve path-derived resource/node identities across edits and cache rebuilds.
        for path in &self.generated {
            if path.ends_with(".tscn") || path.ends_with(".tres") {
                let full = self.stage.path().join(path);
                let text = fs::read_to_string(&full)?;
                let normalized = normalize_native(path, &text)?;
                write_replace(&full, normalized.as_bytes())?;
            }
        }
        let media = self
            .generated
            .iter()
            .filter(|p| p.ends_with(".png") || p.ends_with(".wav"))
            .cloned()
            .collect::<Vec<_>>();
        for path in media {
            let sidecar = format!("{path}.import");
            let text = fs::read_to_string(self.stage.path().join(&sidecar))?;
            let text = text
                .lines()
                .map(|line| {
                    if line.starts_with("uid=") {
                        format!("uid=\"{}\"", resource_uid(&path))
                    } else {
                        line.to_string()
                    }
                })
                .collect::<Vec<_>>()
                .join("\n")
                + "\n";
            self.write(sidecar, text.as_bytes())?;
        }
        run_godot(
            godot,
            self.stage.path(),
            &["--headless", "--import"],
            import_timeout,
        )?;
        // Several conversions may stage at once; only one publishes and
        // imports into the destination at a time.
        let _publishing = publication_lock(&self.output)?;
        let manifest = super::publication::publish(
            self.stage.path(),
            &self.output,
            self.generated,
            self.diagnostics,
            version,
            &self.selection.level,
        )?;
        // Import caches are derived in the destination, not copied from a temporary path.
        // This makes the fresh project immediately runnable with `godot --path`.
        // A batch of conversions sets ASTROLABE_DEFER_IMPORT=1 and imports once
        // after its last publication (tools/port_levels.py).
        if std::env::var_os("ASTROLABE_DEFER_IMPORT").is_none_or(|value| value != "1") {
            run_godot(
                godot,
                &self.output,
                &["--headless", "--import"],
                import_deadline(manifest.files.len()),
            )?;
        }
        Ok(manifest)
    }
}

/// Editor import includes scans, script compilation and native media conversion.
/// Allocate one minute per 2,000 declared outputs, bounded to ten minutes. The
/// complete Manor's previous 8,785-file closure receives five minutes; small
/// isolated conversions keep their one-minute allowance. Private mip inputs are
/// excluded through .gdignore rather than buying time for unused imports.
pub(super) fn import_deadline(file_count: usize) -> Duration {
    Duration::from_secs(file_count.div_ceil(2_000).clamp(1, 10) as u64 * 60)
}

/// The native builder's work grows with the level like the import does, and a
/// batch stages many levels at once. Six minutes covered every level converted
/// alone; toras and toras4 (about 12,700 declared outputs) exceeded it with
/// sixteen conversions staging together. Allocate one minute per 1,000 declared
/// outputs, at least six minutes and at most twenty.
pub(super) fn build_deadline(file_count: usize) -> Duration {
    Duration::from_secs(file_count.div_ceil(1_000).clamp(6, 20) as u64 * 60)
}

/// Exclusive advisory lock held while one conversion publishes into `output`
/// and refreshes its import cache. It is released when the file closes.
fn publication_lock(output: &Path) -> Result<fs::File> {
    let path = output.join("generated/astrolabe-publish.lock");
    fs::create_dir_all(path.parent().expect("lock has a parent"))?;
    let file = fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(&path)
        .with_context(|| format!("open publication lock {}", path.display()))?;
    file.lock()
        .with_context(|| format!("wait for publication lock {}", path.display()))?;
    Ok(file)
}

/// Prepare application scopes away from the consumer until all have succeeded.
pub fn prepare_directory(output: &Path) -> Result<tempfile::TempDir> {
    let stage = tempfile::tempdir()?;
    super::support::stage(stage.path(), output)?;
    Ok(stage)
}

/// Publish a fully prepared set through the same ownership guards as one scope.
pub fn publish_prepared(stage: &Path, output: &Path, godot: &str) -> Result<Manifest> {
    super::support::compatible(stage)?;
    let prepared: Manifest =
        serde_json::from_slice(&fs::read(stage.join("generated/astrolabe-manifest.json"))?)?;
    ensure!(prepared.schema == 2, "unsupported prepared Godot manifest");
    ensure!(
        prepared.support_interface == super::support::INTERFACE,
        "prepared support interface differs from the exporter"
    );
    for (path, expected) in &prepared.files {
        ensure!(
            super::digest(&fs::read(stage.join(path))?) == *expected,
            "prepared generated file changed: {path}"
        );
    }
    let import_timeout = import_deadline(prepared.files.len());
    let _publishing = publication_lock(output)?;
    let manifest = super::publication::publish_scopes(
        stage,
        output,
        prepared.selections,
        prepared.diagnostics,
        prepared.godot_version,
    )?;
    run_godot(godot, output, &["--headless", "--import"], import_timeout)?;
    Ok(manifest)
}
