# Zephyrus disk cleanup and push preparation (2026-11-13)

This is the receipt for a maintenance pass on Zephyrus, followed by a
correction pass on the same day. Nothing was pushed, published or rewritten,
and no `git gc` was run. Only regenerable caches were deleted. The archived
patches, recovery refs, branch list and broken-ref diagnostic are in
[archive-2026-11-13](archive-2026-11-13/README.md).

## Git state

- Branch `main`. Origin `main` is `2c61d85`, read with `git ls-remote origin`
  (and unchanged across the correction pass). Local `main` is ahead by the
  receipt commits only and behind by 0.
- **`git fetch origin` still fails** with
  `fatal: bad object refs/codex/turn-diffs/checkpoints/0b6da14c.../223493b6-...`.
  The ref is an empty loose file left by the Codex turn-diff tool and is the
  only broken ref. Native `git update-ref -d` refuses it
  (`reference broken`), and this pass did not delete raw `.git` files, so it
  is still present. The remedy (Stephen to run) is in the archive README.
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

## Submodules

The eight third-party and `astrolabe-*` pins can be fetched from their remotes
(the `astrolabe-csharp`/`astrolabe-gltf` pins are ancestors of `origin/main`).

These two pins are local-only, and a fresh clone cannot check them out:

| Submodule | Pin | Only local ref | Remote |
|---|---|---|---|
| `reference/BinarySerializer` | `bdec9d1f79c50803b672e9e8192427e76b2a9254` | `astrolabe-csharp-snapshot` | upstream `BinarySerializer/BinarySerializer` lacks it |
| `reference/BinarySerializer.OpenSpace` | `ab4b9cc869e1ebe94e2a456e1dac6749ca2d24f3` | `astrolabe-csharp-snapshot` | upstream `BinarySerializer/BinarySerializer.OpenSpace` lacks it |

Both commits are by UnderSampled, 2026-09-11 ("Preserve local ... edits before
Astrolabe Rust rewrite"). `git ls-remote git@github.com:UnderSampled/<name>.git`
returned `Repository not found` for both names, and `gh` is not installed on
Zephyrus. With no verified fork, `.gitmodules` and the submodule remotes were
left unchanged.

**hype-decomp** (`~/Projects/hype-decomp`) is clean and on `main` at
`a83a9c8`, with no remote. It needs its own GitHub repo, created and pushed by
Stephen. It was left untouched.

## Push blockers and commands for Stephen (not run)

1. Optional, to repair fetch: remove the empty broken ref (exact path in the
   archive README), then run `git fetch origin`.
2. Optional, so fresh clones can check out the two BinarySerializer pins:
   - Create forks `UnderSampled/BinarySerializer` and
     `UnderSampled/BinarySerializer.OpenSpace`.
   - Push the pins to the forks:
     `git -C reference/BinarySerializer push git@github.com:UnderSampled/BinarySerializer.git astrolabe-csharp-snapshot`
     and
     `git -C reference/BinarySerializer.OpenSpace push git@github.com:UnderSampled/BinarySerializer.OpenSpace.git astrolabe-csharp-snapshot`
   - Point the two `.gitmodules` URLs at the forks, then run
     `git submodule sync` and commit.
3. `git -C /home/stephen/Projects/astrolabe push origin main`

Step 3 can run without steps 1 and 2. Without step 2, a fresh clone fails
`git submodule update` for those two reference-only submodules.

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
