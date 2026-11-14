# Zephyrus disk cleanup and push preparation (2026-11-13)

This is the receipt for a maintenance pass on Zephyrus, followed by a
correction pass on the same day. Nothing was pushed, published or rewritten,
and no `git gc` was run. Only regenerable caches were deleted. The archived
patches, recovery refs, branch list and broken-ref diagnostic are in
[archive-2026-11-13](archive-2026-11-13/README.md).

## Git state

- Branch `main`. After the fetch repair, `git fetch origin` succeeds and
  `origin/main` is still `2c61d85`. Local `main` is 3 ahead (the receipt and
  archive commits only) and 0 behind.
- The broken Codex ref that blocked `git fetch` was quarantined; see below.
  `git for-each-ref` reports no broken refs, and `git refs verify` passes.
- **Held, uncommitted and untouched:** `godot/project.godot`. It is an editor
  re-save: sections reordered and `export/convert_text_resources_to_binary=true`
  removed, the same shape as the closeout's `stephen-project.godot.patch`.
  Stephen decides.
- **Route-bot `--aim` WIP:** not applied to `main`. The original stays at
  `output/demo-closeout-20261105/tracked/worker-route-bot-wip.patch`. A
  byte-identical archival copy is tracked at
  `archive-2026-11-13/worker-route-bot-wip.patch` (sha256 `aafaf4a3...bfc68`,
  6,818 B). It applies cleanly to `2c61d85`.
- **58 of 77 local branches** hold commits absent from `main`. They are listed
  in the archive and kept as local refs; origin has only `main` and `gltf`.
  Local `gltf` (`aa688f4`) is not an ancestor of `origin/gltf` (`940c454`); it
  is not part of the push.
- **Build:** `cargo check --locked --all-targets` passed (27 s) in the first
  pass. The release build was not rebuilt because `target/release/orrery` was
  serving the Orrery MCP server.

## Broken ref quarantine (authorized)

Stephen authorized quarantining this one file. The pre-checks all passed:

- canonical gitdir `/home/stephen/Projects/astrolabe/.git`, and the file's
  realpath lies under `.git/refs/codex/turn-diffs/`
- regular file, not a symlink, 0 bytes
- not in `packed-refs`, and no reflog file
- no process holds it open, and no `git` process was running

`stat` before the move:

```
path=.git/refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0
size=0 mode=644(-rw-r--r--) mtime=2026-09-21 01:42:51.992713503 -0400 inode=46061530 dev=35 links=1
```

Quarantine location (ignored, same btrfs filesystem, moved with a rename):
`output/ref-quarantine-20261113/223493b6-15ea-4c40-922b-4e1a596f52d0`.

The rename kept inode 46061530, and the ref is gone from `.git/refs`. Nothing
else under `.git` was touched. Afterwards `git fetch origin` exited 0 with no
new objects (`origin/main` `2c61d85`, `origin/gltf` `940c454`). The three
`refs/keep/astrolabe-cleanup-20261113/*` refs still resolve to their full
hashes.

To restore the ref, from the repository root:
`mv -n output/ref-quarantine-20261113/223493b6-15ea-4c40-922b-4e1a596f52d0 '.git/refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0'`
(restoring it breaks `git fetch` again).

## Submodules

The eight third-party and `astrolabe-*` pins can be fetched from their remotes
(the `astrolabe-csharp`/`astrolabe-gltf` pins are ancestors of `origin/main`).

Two pins are local-only:

| Submodule | Pin | Only local ref | Remote |
|---|---|---|---|
| `reference/BinarySerializer` | `bdec9d1f79c50803b672e9e8192427e76b2a9254` | `astrolabe-csharp-snapshot` | upstream `BinarySerializer/BinarySerializer` lacks it |
| `reference/BinarySerializer.OpenSpace` | `ab4b9cc869e1ebe94e2a456e1dac6749ca2d24f3` | `astrolabe-csharp-snapshot` | upstream `BinarySerializer/BinarySerializer.OpenSpace` lacks it |

- **Already published, not new.** `git ls-tree origin/main` shows the same two
  gitlinks as `HEAD`, and they have been there since `d116c85` (2026-09-12).
  `git log origin/main..HEAD` touches neither path nor `.gitmodules`. The
  local commits add no new submodule requirement.
- **Not needed for the main build.** No Cargo path dependency, build script or
  tool reaches into `reference/`. The workspace members are `crates/*` plus the
  root package, and the repository has no CI config. AGENTS.md and the README
  describe both submodules as former C# dependencies kept as research
  references. A fresh clone can build without initializing them; only
  `git submodule update --init` of those two paths fails.
- **No forks exist.** The owner, from `origin`, is `UnderSampled`
  (`git@github.com:UnderSampled/astrolabe.git`). `ssh -T git@github.com`
  authenticates as `UnderSampled`. `gh` is not installed, and there is no
  credential-helper username. `git ls-remote git@github.com:UnderSampled/BinarySerializer.git`
  and the same for `BinarySerializer.OpenSpace` both return
  `Repository not found` while authenticated as the owner, so neither fork
  exists. `.gitmodules` is unchanged.

**hype-decomp** is not a submodule or gitlink of Astrolabe, so its missing
remote does not block pushing Astrolabe. Separately, a Sandbox workspace that
continues the decompilation would need it as its own GitHub repo (clean,
`main` at `a83a9c8`, no remote). Its local inputs (`disc/` copy, `reference/ghidra`
and the profile executables, `evidence/*.asm`) are ignored and would need a
separate transfer. It was left untouched.

## Push readiness and commands for Stephen (not run)

- **Ready now:** `git -C /home/stephen/Projects/astrolabe push origin main`
  publishes the three receipt and archive commits.
- **Optional (C# research references only):** to make
  `git submodule update --init` work on fresh clones for the two
  BinarySerializer paths:
  1. Create `UnderSampled/BinarySerializer` and
     `UnderSampled/BinarySerializer.OpenSpace` on GitHub.
  2. Push the pins:
     `git -C reference/BinarySerializer push git@github.com:UnderSampled/BinarySerializer.git astrolabe-csharp-snapshot`
     and
     `git -C reference/BinarySerializer.OpenSpace push git@github.com:UnderSampled/BinarySerializer.OpenSpace.git astrolabe-csharp-snapshot`
  3. Point the two `.gitmodules` URLs at the forks, run `git submodule sync`,
     commit, then push `main` again.
- **Held:** `godot/project.godot` stays dirty and is not part of the push.

## Worktree metadata pruned, and a sequencing slip

`git worktree prune` removed 15 entries whose `/tmp/astrolabe-*` gitdirs no
longer existed; `--dry-run` and path checks confirmed each one. The slip: the
real prune ran in the same command as the HEAD reachability check, before its
result was read. Twelve HEADs remain as branches. Three detached HEADs were
left unreferenced. They are now held by `refs/keep/astrolabe-cleanup-20261113/<hash>`
(listed in the archive), and each ref was read back with `git rev-parse`:

- `b56a354d9760fa329f7318dc9370bf37c79e97dc` is unique. Its patch is tracked in
  the archive (sha256 `22495ff6...c7075`, 140,446 B).
- `b9c351f8f29051cfaa653f742232e71950cc50c3` and
  `458871fcb4ef2f0f9d38093f5efc2c4a27abbe00` are patch-equivalent to `main`.

Ignored copies of all three patches are also in `output/worktree-prune-20261113/`.

## Disk cleanup

Free space on `/home` (btrfs, compress=zstd:1): 75,398,234,112 B before,
87,260,401,664 B after deletion (+11,862,167,552 B), and 87,004,336,128 B at
the correction pass (after `cargo check`). The deleted items held
38,733,855,388 B apparent and 24,963,883,008 B btrfs-exclusive (uncompressed).
Most of the reported 455 GiB is reflink-shared: TestResults is 250.7 GiB
apparent but 55.1 GiB exclusive.

Deleted (cargo targets through `cargo clean` after `--dry-run`, generated
projects through a guarded `rm`):

- `output/cargo-target-actor-baseline`, `output/cargo-target-actor-instancing`,
  `output/target-routes`, `.spikes/loading-vignette-target`
- `output/worktrees/{brigand-regressions-20261104,manoir-maps,hud-atlastexture-crop,intro-camera-export-gate-20261008,intro-camera-source-pass}/target`
- the two noncamera-ai-interactions cargo targets under
  `output/worktrees/noncamera-ai-interactions-20261008/output/{build,builds}/`,
  and `output/worktrees/save-global-dsg147/output/tmp/save-dsg147/cargo-target`
- `output/full-game/project`, `output/full-game/project3` (pristine
  `init-godot`+`port` outputs of `convert_all.sh`/`convert_all3.sh`; their
  binaries, logs and result tables are kept)

### Guard failure

The delete loop opened with `pgrep -x cargo rustc godot >/dev/null && abort`.
`pgrep` accepts only one pattern, so it exited 2 with a usage error, the `&&`
never fired, and the loop ran with no live process guard. The script was an
inline one-off and is retired. The corrected check, verified on Zephyrus
(rc=1 means no match; the old form returns rc=2):

```
if pgrep -a -x '(cargo|rustc|godot|godot4|wine|wine64|wineserver)'; then exit 1; fi
```

What was independently verified before the loop:

- a full `ps` scan found no cargo, rustc, Godot, Wine or game process; the
  only related process was the Orrery MCP server running `target/release/orrery`,
  and `target/` was skipped;
- a `/proc/*/{cwd,exe}` scan and a `/proc/*/fd` scan found no process using
  `output/`, `.spikes/` or `TestResults/`;
- each path's realpath, symlink status and contents (cargo, or
  `project.godot` with no files newer than the run's result file) were checked.

What was not verified: that no new process started between those scans
(minutes earlier) and the deletions. `pgrep` found none immediately after
the loop.

### Skipped

- eight older cargo targets without `CACHEDIR.TAG` (cargo refuses them)
- `target/` (in use by Orrery)
- `full-game/project2` (opened in the editor after generation) and `project4`
- `manoir-maps/output/mm` and the worktrees' `output/` evidence
- TestResults recordings cited by notes, and all human takes
- savegame investigations and backups
- `godot/` caches and generated content

Sizes of the preserved takes, backups, saves and `Savefile_EN.zip` (hash) were
re-checked unchanged after deletion.

## Sandbox game copy

`sandbox:/home/stephen/hype` matches `disc/` exactly: 1,448 files, no
symlinks, and the same manifest. The manifest is
`LC_ALL=C find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum`,
whose digest is `6ae54490...7e3332` (the earlier `8aae2dbc...` used en_US
collation). The version is `b096 anglaise / 28 octobre 1999`.
`reference/Savefile_EN.zip`, `reference/hype_patch/` and
`reference/decompilation/` are ignored and absent from that copy.
