# Zephyrus disk cleanup and push preparation (2026-11-13)

Receipt for a maintenance pass on Zephyrus. No push, branch creation, history
rewrite or `git gc` was done. Only regenerable caches were removed.

## Git state

- `main` = `origin/main` = `2c61d85` before this receipt commit (verified with
  `git ls-remote origin`; `git fetch origin` fails locally with
  `bad object refs/codex/turn-diffs/checkpoints/...`, a broken Codex turn-diff
  ref, left untouched).
- Held, uncommitted: `godot/project.godot` (editor re-save: section reorder and
  removal of `export/convert_text_resources_to_binary=true`, same shape as the
  closeout's `stephen-project.godot.patch`). Not committed; Stephen decides.
- Route-bot `--aim` work in progress stays out of `main`. It is preserved only as
  `output/demo-closeout-20261105/tracked/worker-route-bot-wip.patch`
  (sha256 `aafaf4a3...bfc68`, applies cleanly to `2c61d85`). It is ignored
  output and will not travel through GitHub.
- 58 of 77 local branches hold commits absent from `main`; origin has only
  `main` and `gltf`. They are not part of the push.
- Submodules: `reference/BinarySerializer` (`bdec9d1`) and
  `reference/BinarySerializer.OpenSpace` (`ab4b9cc`) pin local-only commits
  ("Preserve local ... edits before Astrolabe Rust rewrite", 2026-09-11) that
  are not on their third-party upstreams; a fresh clone cannot check them out
  until they are published to a fork. The other eight pins are on their remotes
  (`astrolabe-csharp`/`astrolabe-gltf` pins are ancestors of `origin/main`).
- `cargo check --locked --all-targets` passed (27 s). The release build was not
  rebuilt because `target/release/orrery` was serving the Orrery MCP server.

## Worktree metadata pruned

`git worktree prune` removed 15 entries whose `/tmp/astrolabe-*` gitdirs no
longer existed (confirmed by `--dry-run` and path checks). Twelve HEADs remain
as branches. Three detached HEADs are no longer referenced by any ref; patches
are saved under `output/worktree-prune-20261113/`:

- `b56a354` "Port Fix armor catalog and AI operations": not patch-equivalent to
  `main` or the armor branches. Recover with `git branch <name> b56a354` before
  any gc.
- `b9c351f` (1 commit) and `458871f` (4 commits): patch-equivalent to `main`
  (`git cherry`).

## Disk cleanup

Free space on `/home` (btrfs, compress=zstd:1): 75,398,234,112 B before,
87,260,401,664 B after deletion (+11,862,167,552 B on disk). The deleted items
held 38,733,855,388 B apparent and 24,963,883,008 B btrfs-exclusive
(uncompressed). Most of the reported 455 GiB is reflink-shared: TestResults is
250.7 GiB apparent but 55.1 GiB exclusive.

Deleted (cargo targets through `cargo clean`, generated projects through a
guarded `rm`):

- `output/cargo-target-actor-baseline`, `output/cargo-target-actor-instancing`,
  `output/target-routes`, `.spikes/loading-vignette-target`
- `output/worktrees/{brigand-regressions-20261104,manoir-maps,hud-atlastexture-crop,intro-camera-export-gate-20261008,intro-camera-source-pass}/target`
- `output/worktrees/noncamera-ai-interactions-20261008/output/{build,builds}/*`
  cargo targets, `output/worktrees/save-global-dsg147/output/tmp/save-dsg147/cargo-target`
- `output/full-game/project`, `output/full-game/project3` (pristine
  `init-godot`+`port` outputs of `convert_all.sh`/`convert_all3.sh`; their
  binaries, logs and result tables are kept)

Skipped: eight older cargo targets without `CACHEDIR.TAG` (cargo refuses them),
`target/` (Orrery in use), `full-game/project2` (opened in the editor after
generation) and `project4`, `manoir-maps/output/mm`, the worktrees' `output/`
evidence, TestResults recordings cited by notes, all human takes, savegame
investigations, backups, `godot/` caches and generated content.

## Sandbox game copy

`sandbox:/home/stephen/hype` matches `disc/` exactly: 1,448 files, no
symlinks, and the same manifest. The manifest is
`LC_ALL=C find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum`,
whose digest is `6ae54490...7e3332` (the earlier `8aae2dbc...` used en_US
collation). The version is `b096 anglaise / 28 octobre 1999`.
`reference/Savefile_EN.zip`, `reference/hype_patch/` and
`reference/decompilation/` are ignored and absent from that copy.
