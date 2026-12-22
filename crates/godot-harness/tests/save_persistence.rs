use anyhow::{Context, Result, ensure};
use std::{fs, path::PathBuf, process::Command};

#[test]
#[ignore = "requires generated local manor and Godot; selected by --local"]
fn native_manor_save_survives_fresh_process_and_rejects_bad_slots() -> Result<()> {
    let project = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../godot");
    ensure!(
        project
            .join("generated/hype/levels/manoir/level.tscn")
            .is_file(),
        "generate the local manor before running the save proof"
    );
    let temporary = tempfile::tempdir()?;
    let evidence = if let Some(root) = std::env::var_os("ASTROLABE_EVIDENCE_DIR") {
        let path = PathBuf::from(root).join("godot-save-persistence");
        fs::create_dir_all(&path)?;
        path
    } else {
        temporary.path().join("evidence")
    };
    fs::create_dir_all(&evidence)?;
    let data = temporary.path().join("data");
    fs::create_dir_all(&data)?;
    let engine = std::env::var("ASTROLABE_GODOT").unwrap_or_else(|_| "godot".into());
    let xvfb_run = std::env::var("ASTROLABE_XVFB_RUN").unwrap_or_else(|_| "xvfb-run".into());
    for (stage, expected) in [
        (
            "write",
            "SAVE_PROOF wrote mana=23, inventory=2, gold=0, sentinel=-1 and optional Global DSG[147]; invalid write preserved slot",
        ),
        (
            "reload",
            "SAVE_PROOF fresh process restored mana=23, inventory=2, optional Global DSG[147] and explicit gold zero",
        ),
        (
            "corrupt",
            "SAVE_PROOF corrupt, unsupported version, extra state, noncanonical inventory keys, out-of-range quantity, legacy quantity=-2 and malformed optional DSG[147] rejected; legacy optional omission accepted",
        ),
    ] {
        let mut launch = if cfg!(target_os = "macos") {
            let mut command = Command::new(&engine);
            command.arg("--headless");
            command
        } else {
            let mut command = Command::new(&xvfb_run);
            command
                .args(["-a", "-s", "-screen 0 1024x768x24 -nolisten tcp"])
                .arg(&engine)
                .env("XDG_SESSION_TYPE", "x11");
            command
        };
        let output = launch
            .args([
                "--path",
                project.to_str().context("non-UTF-8 project path")?,
                "--script",
                "res://tests/save_persistence.gd",
                "--",
                stage,
            ])
            .env("HOME", temporary.path())
            .env("XDG_DATA_HOME", &data)
            .env_remove("WAYLAND_DISPLAY")
            .output()
            .with_context(|| format!("starting isolated Godot {stage} stage"))?;
        let log = format!(
            "exit_status: {}\nstdout:\n{}\nstderr:\n{}",
            output.status,
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        fs::write(evidence.join(format!("{stage}.log")), &log)?;
        let proof_found = log.contains(expected);
        let first_unrecognized_error = log
            .lines()
            .find(|line| line.starts_with("ERROR:") && !allowed_error(stage, line));
        let first_error = log.lines().find(|line| line.starts_with("ERROR:"));
        let first_script_error = log.lines().find(|line| line.starts_with("SCRIPT ERROR:"));
        let classified = classify_stage_log(
            stage,
            expected,
            &log,
            output.status.success(),
            output.status.code(),
        );
        ensure!(
            classified.is_ok(),
            "Godot {stage} stage failed: status={}, proof_marker={proof_found}, first_unrecognized_error={first_unrecognized_error:?}, first_error={first_error:?}, first_script_error={first_script_error:?}, classifier={:?}; see {}",
            output.status,
            classified.err(),
            evidence.join(format!("{stage}.log")).display(),
        );
        if stage == "write" {
            let slot = if cfg!(target_os = "macos") {
                temporary.path().join(
                    "Library/Application Support/Godot/app_userdata/Astrolabe/manoir-save.cfg",
                )
            } else {
                data.join("godot/app_userdata/Astrolabe/manoir-save.cfg")
            };
            fs::copy(&slot, evidence.join("saved-slot.cfg"))
                .with_context(|| format!("preserving native slot {}", slot.display()))?;
        }
    }
    Ok(())
}

#[test]
#[ignore = "requires Godot; selected by --local"]
fn optional_global_brain_state_survives_fresh_processes() -> Result<()> {
    let project = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../godot");
    let scratch_root = project
        .parent()
        .context("Godot project has no repository root")?
        .join("output/tmp");
    fs::create_dir_all(&scratch_root)?;
    let temporary = tempfile::Builder::new()
        .prefix("save-global-dsg147-")
        .tempdir_in(&scratch_root)?;
    let data = temporary.path().join("data");
    let config = temporary.path().join("config");
    let cache = temporary.path().join("cache");
    for path in [&data, &config, &cache] {
        fs::create_dir_all(path)?;
    }
    let engine = std::env::var("ASTROLABE_GODOT").unwrap_or_else(|_| "godot".into());
    for (stage, marker) in [
        (
            "optional-write",
            "SAVE_OPTIONAL_FRESH_WRITE native checkpoint persisted explicit Global DSG[147]=false",
        ),
        (
            "optional-reload",
            "SAVE_OPTIONAL_FRESH_RELOAD fresh process restored explicit Global DSG[147]=false",
        ),
    ] {
        let output = Command::new(&engine)
            .args([
                "--headless",
                "--path",
                project.to_str().context("non-UTF-8 Godot project path")?,
                "--script",
                "res://tests/save_persistence.gd",
                "--",
                stage,
            ])
            .env("HOME", temporary.path())
            .env("XDG_DATA_HOME", &data)
            .env("XDG_CONFIG_HOME", &config)
            .env("XDG_CACHE_HOME", &cache)
            .output()
            .with_context(|| format!("starting isolated Godot {stage} save-state stage"))?;
        let log = format!(
            "exit_status: {}\nstdout:\n{}\nstderr:\n{}",
            output.status,
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        ensure!(
            output.status.success() && log.contains(marker) && !log.contains("SCRIPT ERROR:"),
            "Godot {stage} optional Global DSG[147] round-trip failed: {log}"
        );
    }
    Ok(())
}

fn classify_stage_log(
    stage: &str,
    expected_marker: &str,
    log: &str,
    status_success: bool,
    status_code: Option<i32>,
) -> Result<()> {
    ensure!(
        log.contains(expected_marker),
        "missing stage success marker"
    );
    if let Some(line) = log.lines().find(|line| line.starts_with("SCRIPT ERROR:")) {
        anyhow::bail!("unexpected script error: {line}");
    }

    let errors = log
        .lines()
        .filter(|line| line.starts_with("ERROR:"))
        .collect::<Vec<_>>();
    if let Some(line) = errors.iter().find(|line| !allowed_error(stage, line)) {
        anyhow::bail!("unexpected engine error: {line}");
    }

    if status_success {
        return Ok(());
    }
    if status_code == Some(1)
        && !errors.is_empty()
        && errors.iter().all(|line| known_scene_error(line))
    {
        return Ok(());
    }
    anyhow::bail!("unexpected process exit status: code={status_code:?}")
}

fn allowed_error(stage: &str, line: &str) -> bool {
    known_scene_error(line)
        || (stage == "corrupt"
            && line.starts_with("ERROR: ConfigFile parse error at user://manoir-save.cfg"))
}

fn known_scene_error(line: &str) -> bool {
    line.starts_with("ERROR: Attempting to initialize the wrong RID")
        || line.starts_with("ERROR: Initializing already initialized RID")
        || line.starts_with("ERROR: Parameter \"mem\" is null.")
        || line.starts_with("ERROR: Parameter \"m\" is null.")
        || line.starts_with("ERROR: unimplemented base type encountered in renderer scene cull")
        || line.starts_with("ERROR: Unsupported compiled behavior:")
        || line.starts_with("ERROR: Parameter \"t\" is null.")
        || line.starts_with("ERROR: Another resource is loaded from path ")
        || line.starts_with(
            "ERROR: 1 RID allocations of type 'PN13RendererDummy14TextureStorage12DummyTextureE' were leaked at exit.",
        )
}

#[cfg(test)]
mod tests {
    use super::classify_stage_log;

    const MARKER: &str = "SAVE_PROOF stage completed";
    const KNOWN: &str = "ERROR: Unsupported compiled behavior: test";

    #[test]
    fn rejects_unknown_engine_error_even_when_process_exits_successfully() {
        let log = format!("{MARKER}\nERROR: unknown failure\n");
        assert!(classify_stage_log("write", MARKER, &log, true, Some(0)).is_err());
    }

    #[test]
    fn rejects_script_error_even_with_known_engine_diagnostics_and_exit_one() {
        let log = format!("{MARKER}\n{KNOWN}\nSCRIPT ERROR: unknown failure\n");
        assert!(classify_stage_log("reload", MARKER, &log, false, Some(1)).is_err());
    }

    #[test]
    fn rejects_missing_success_marker() {
        assert!(classify_stage_log("write", MARKER, "completed\n", true, Some(0)).is_err());
    }

    #[test]
    fn accepts_clean_success_and_known_scene_diagnostics() {
        assert!(classify_stage_log("write", MARKER, MARKER, true, Some(0)).is_ok());
        let with_diagnostic = format!("{MARKER}\n{KNOWN}\n");
        assert!(classify_stage_log("reload", MARKER, &with_diagnostic, true, Some(0)).is_ok());
        assert!(classify_stage_log("reload", MARKER, &with_diagnostic, false, Some(1)).is_ok());
    }

    #[test]
    fn accepts_expected_corrupt_slot_diagnostic_only_in_corrupt_stage() {
        let log = format!(
            "{MARKER}\nERROR: ConfigFile parse error at user://manoir-save.cfg:0: Unexpected EOF while parsing simple tag.\n"
        );
        assert!(classify_stage_log("corrupt", MARKER, &log, true, Some(0)).is_ok());
        assert!(classify_stage_log("write", MARKER, &log, true, Some(0)).is_err());
    }
}
