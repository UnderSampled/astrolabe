# Sandbox development environment (2026-11-14)

Kip's account on Sandbox (Guix System, 2× Xeon 8160, Tesla V100 32 GB, no
desktop or audio). One canonical checkout at `/home/kip/Projects/astrolabe`,
cloned over HTTPS from `github.com/UnderSampled/astrolabe` at `main`
`8c8885c`. Reference submodules are not initialized, because the Rust workspace
doesn't need them.

## Enter, build, run

```sh
. ~/.local/share/astrolabe-dev/env.sh        # tools on PATH, cd to the repo
cargo build --release --locked
target/release/astrolabe prepare-game disc godot
target/release/astrolabe port disc godot --level brigand
```

Rendered run on a private virtual display (software GL; never the host's displays):

```sh
env -u DISPLAY -u WAYLAND_DISPLAY XDG_DATA_HOME=$PWD/output/xdg/data \
  XDG_CONFIG_HOME=$PWD/output/xdg/config XDG_CACHE_HOME=$PWD/output/xdg/cache \
  xvfb-run -a -s '-screen 0 1024x768x24' godot --path godot --audio-driver Dummy --resolution 1024x768
```

`~/.local/share/astrolabe-dev/capture-standard.sh OUT SECONDS STEP`, run under
the same `xvfb-run`, launches the game, captures the menu with `xwd`, presses
Enter (New Game is focused when no save exists) and captures every STEP seconds.
Bounded standard-path smoke: `ASTROLABE_SMOKE=new` on the same command exits
0 once the Manoir is playable.

`tools/gate.py` is **not** usable here as is: its `route` check runs the paused
route bot, `original` needs the Zephyrus Wine harness, and its save fixture
`reference/Savefile_EN.zip` isn't in GitHub. Run individual checks instead.

`tools/test.py` doesn't run here either: it requires cargo-nextest 0.9.145,
which isn't installed (checked 2026-11-14). `cargo test --locked --lib` runs the
library unit tests directly (170 pass, 43 need local capabilities and are
ignored), and `cargo clippy --locked --all-targets -- -D warnings` is clean
since `9c319d7`.

## Toolchain

- Guix profile `~/.local/share/astrolabe-dev/profile` from `manifest.scm`,
  pinned by `channels.scm` (guix `e343ff0`). It holds Rust 1.93.0 (cargo,
  clippy, rustfmt), gcc-toolchain 16.1.0, xorg-server 21.1.23 (Xvfb),
  xvfb-run, Mesa 26.0.2, xdotool, xwd and ImageMagick. Rebuild it only
  deliberately: `guix time-machine -C channels.scm -- package -p profile -m manifest.scm`.
- Godot: the official `Godot_v4.7.2-stable_linux.x86_64.zip` (SHA-256
  `cadd3204…5329e4`, also checked against SHA512-SUMS.txt) is in
  `~/.local/opt/godot-4.7.2-stable/`, reached through the `godot` wrapper in
  `~/.local/share/astrolabe-dev/bin`. Guix has no `/lib64/ld-linux`, so the
  binary's ELF interpreter was patched to the profile's `ld.so`, and the wrapper
  supplies `LD_LIBRARY_PATH`. **Patching its RUNPATH with patchelf makes Godot
  segfault**, so that was not done. Guix's own `godot` is 4.6 and isn't used.
- Rendering: `xvfb-run` gives Mesa llvmpipe (GL 4.5, software). Measured about
  130 FPS on the menu and 7–12 FPS in the Manoir, so this is fine for
  conversion, smoke runs and screenshots, not for frame-rate or timing work.
  NVIDIA GLX can't drive Xvfb, and Gamescope (Zephyrus's GPU route in
  `tools/gate.py`) isn't packaged in Guix. Hardware rendering is untested
  here, not ruled out.

## Game data

`disc/` is a reflinked copy of the owner account's `~/hype` (Hype `b096 anglaise`,
28 octobre 1999), owned by kip. Check it with:

```sh
cd disc && LC_ALL=C find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum
```

It should give `6ae544904e6e029ccc9db60d0f23df14dd006c07084b549cc46aeec1de7e3332`,
for 1448 files, 109 directories and no symlinks. The original was unchanged
after the copy. It holds no saves, so Load Game and the save-start checks need
a save fixture brought from Zephyrus.

## First results on Sandbox (main 8c8885c)

- `cargo build --release --locked`: 3 min 21 s. `cargo check --locked --all-targets`:
  passes with no warnings.
- `cargo check --locked --workspace --all-targets` fails only in
  `crates/orrery/tests/comparison.rs:37,61`, where stale test fixtures are
  missing `Perso.capabilities` and `Scene.always_active`/`loading`. This is the
  same on any host, not a Sandbox problem.
- `prepare-game`: 18 min 08 s (scene 749 s, mostly Godot import). Brigand port:
  13 min 00 s. Manifest: Godot `4.7.2.stable.official.ed1daf0bf`, support
  interface 101, five selections (manoir, menu, inventory, pause-menu,
  brigand) with 21,336 files. All hashes match, and nothing is stale.
- The standard launch under Xvfb reached the menu. Enter started New Game, the
  opening played through to the control handoff at about 240 s of wall time,
  and the only error was the absent `res://game/saves` directory. Screenshots
  are in the ignored `output/sandbox-setup/screenshots/`.
- `ASTROLABE_SMOKE=new` under Xvfb: `SMOKE playable 22844 ms in
  res://generated/hype/levels/manoir/level.tscn`, exit 0.

## Related local projects

`/home/kip/Projects/hype-decomp` holds the verified transfer of Zephyrus's
local-only repository (`main` `a83a9c8`, no remote), including the ignored
Ghidra material.
