# Zephyrus development-copy retirement (2026-11-13)

UnderSampled asked to keep only `~/Projects/astrolabe` and retire the
agent development copies, merging any patches worth keeping. This is the
receipt for that run.

## Checkpoint 1: inventory and reconciliation (before any removal)

- Baseline `godot/project.godot` sha256:
  `62979a26e2df137a1963fa3c9131b553ef601526f0b3d355a88bffe9cb7140f8`
  (index empty).
- Baseline free space: 86,924,509,184 B.
- Inventory:
  - 60 registered worktrees besides the canonical checkout (52 under
    `output/worktrees`, 3 under `.spikes`, 1 under `~/.codex/worktrees`,
    4 under `~/Documents/Codex/2026-10-03`);
  - 4 separate clones under `output/worktrees` (`intro-camera-source-pass`,
    `intro-music-source-20261008`, `load-error-recovery-20261008`,
    `manor-pickup-barrel-20261008`);
  - 11 unversioned `.spikes` entries;
  - sibling scratch dirs `~/Projects/astrolabe-wt`,
    `astrolabe-review-20261101` and `astrolabe-session-20261102`.
- Protection refs created under `refs/keep/astrolabe-retired-20261113/`:
  - the six detached worktree HEADs (`detached-head-<full hash>`); five are
    patch-equivalent to `main`, and `c11dc5e` (Codex d927 checkpoint) is unique;
  - `new-game-load-game-wip-2726b89f0efcb5487984b9279d972a418e449c66`, a
    `git stash create` snapshot of that worktree's 22 uncommitted files;
  - every branch and the stash of the four clones (`clone-<name>/heads/*`,
    `clone-manor-pickup-barrel-20261008/stash`).
- Patch decisions so far:
  - `b56a354` (armor catalog/AI): all 1,213 substantive added lines are present
    in current `main`, so it is already merged. Note only.
  - `new-game-load-game` WIP: 384/484 added lines are present in `main`, and the
    rest conflicts with a month of newer save/menu work. Archived, not applied.
  - `intro-camera-source-pass` clone: 5 unique commits (2026-10-07 mode-zero
    camera), 70–89% of their lines present in `main` and superseded by later
    camera work. Archived, not applied.
  - `actor-baseline-20261104` dirty test edit and `session-recovery-20261008`
    dirty note edit: both already in `main`. Note only.
  - Other untracked files in worktrees: Godot `.uid` stubs and tmp logs
    (irrelevant). `hud-artwork/evidence/` and `menu-destinations/validation/` are
    evidence, so those worktrees are kept.

## Checkpoint 2: removal rules and batch 1

A copy is retired only if all of these hold:

- its HEAD is held by a branch or keep ref;
- its tracked changes are in `main` or preserved (stash-create keep ref plus an
  archived patch);
- its untracked files are only regenerable stubs or logs;
- its ignored content has no saves, captures or notes-cited evidence.

Otherwise it is kept.

The per-batch guard (`pgrep -a -x` over godot/cargo/rustc/wine/ffmpeg/game
executables, plus a `/proc` cwd/exe/fd scan of the exact paths) was tested
before use. It reported a hit for the canonical checkout (Orrery's cwd), clear
for an idle worktree, and an error for a missing path.

Batch 1: 32 clean registered worktrees, removed with a non-force
`git worktree remove`. Their branches stay; their small output files
(json/log run metadata, cargo targets) are not cited by notes. Worktrees cited
only as provenance ("work lived in `output/worktrees/<name>`, branch X") keep
that provenance through the branch.

## Result

### Removed (39 development copies and 3 backup folders)

- **Batch 1, 32 clean worktrees** (non-force `git worktree remove`, all rc=0):
  - `actor-instancing-20261104`, `ai-control-flow-20261008`,
    `ai-frame-query-20261008`, `ai-presentation-audio-20261008`,
    `audio-channel-semantics-20261009`, `camera-sector-index-20261009`,
    `camera-shift-alpha-20261008`, `camera437-audit-20261008`,
    `death-fall-static-sol-20261008`, `dialogue-control-handoff-20261008`,
    `follow-camera-runtime-20261009`, `fork-save-global-dsg147-20261008`
  - `hud-atlastexture-crop`, `intro-camera-export-gate-20261008`,
    `integration-manor-static-20261008`, `level-transition-current-main-20261007`,
    `level-transition-fixes-20261007`, `level-transition-sound-audit`,
    `loading-screens`, `manor-camera-dialogue-static-20261008`,
    `manor-visual-gmt-diffuse-20261008`, `native-mip-texture-export`
  - `new-game-dialogue-gate-sol-20261009`, `noncamera-ai-interactions-20261008`,
    `overnight-integration-20261009`, `save-ai-catalogue`, `save-global-dsg147`,
    `save-persistence-fixture-20261009`, `save-startup-sol-20261009`,
    `shield-opacity-20261009`, `sol-loading-native-20261009`, `ste-fade-texture`

  Patch decision: none needed. Their commits are on kept branches, or are
  patch-equivalent to `main` and held by `detached-head-*` refs.
- **Batch 2, 5 worktrees with preserved changes.** Non-force was refused as
  expected. `--force` was used only after the stash-create snapshot read back
  with zero diff against both worktree and index.
  - `actor-baseline-20261104`: test edit already in `main`; ref
    `actor-baseline-20261104-wip-f621e594…`.
  - `session-recovery-20261008`: note edit superseded by `main`; ref
    `session-recovery-20261008-wip-d16c2cd9…`.
  - `new-game-load-game`: archived as
    `archive-2026-11-13/new-game-load-game-wip.patch`; ref
    `new-game-load-game-wip-2726b89f…`.
  - `load-restore-position-20261008` and `restore-float32-boundary-20261008`:
    the only untracked files were Godot startup logs (101 to 431 B; sha256
    `1fb0f12c…` and `e52cc9fc…`), irrelevant.
- **Two separate clones** (guarded `rm` of the exact path, after importing all
  branches and reflog-only commits into keep refs):
  - `output/worktrees/intro-camera-source-pass`: 5 unique camera commits
    archived as `archive-2026-11-13/intro-camera-source-pass-5commits.patch`;
    reflog-only `2230ef1` held by `clone-intro-camera-source-pass/reflog-2230ef15…`.
  - `output/worktrees/load-error-recovery-20261008`: all 5 commits already in
    `main` by patch; the untracked `.check-tmp` held 202 B of logs.
- **Redundant backups** (guarded `rm` of the exact path):
  - `output/dialogue-handoff-backup-20261104b`: redundant with `…20261104`,
    whose font edit is byte-identical.
  - `output/archived-godot-manor-edits-20261003-pre-gogoud`: generated, with
    two identical trees; `backup.json` records "I do not have any edits I need
    to keep".
  - `output/demo-closeout-20261105/generated-before`: previous generated output.

### Retained (23 registered worktrees and 2 clones)

- **Worktrees holding notes-cited evidence:**
  - `fork-first-integration-20261008` (camera437 audit,
    fork-first-integration notes)
  - `location-title-20261008` (`output/location-title-evidence/`)
  - `manor-courtyard-collision-20261008` (`output/courtyard-trace-20261008/`)
  - Codex `task-4/astrolabe-inventory` and `task-4/astrolabe-pause`
    (cinematic-opening-source notes cite their `results.json`)
- **Worktrees holding port saves or `.sav` files:**
  - `.spikes/csharp-backend`, `.spikes/dialogue-pages` and
    `.spikes/loading-vignette` (`godot/game/saves`)
  - `brigand-regressions-20261104` (saves and TestResults)
  - `save-currency-semantic-binding`
  - `save-global-progression` (4 `.sav` in `output/`)
- **Worktrees holding TestResults or validation evidence:**
  - `actor-world-save-restoration`, `brain-snapshot-integration-20261008`,
    `intro-armor-camera437-20261008`
  - Codex `.codex/worktrees/d927` (its unique commit `c11dc5e` is also
    held by a keep ref)
  - Codex `task-2/astrolabe-ui`
  - `menu-destinations-20261008` (`validation/`)
  - `hud-artwork` (untracked `evidence/`, 3,367 converted-texture files)
- **Other unseparable content:**
  - `inventory-elements-animations` (48 PNG in `output/`)
  - Codex `task-4/astrolabe-menu` (PNG/WAV in `output/`)
  - `raw237-visual-runtime-20261008` (`output/material-inspection/`)
  - `readable-c-astra-fast-20261008` (`output/` research: readable C, asm and
    notes; raw asm is game-derived and cannot be committed)
  - `manoir-maps` (`output/mm` run records; `output/full-game/*.sh` run from it)
- **Clones holding evidence:**
  - `intro-music-source-20261008` (`output/music-evidence`)
  - `manor-pickup-barrel-20261008` (`output/evidence` plus a stash)

  Both have all refs, and the stash, imported into keep refs.
- **Not development copies, left alone:** the 11 unversioned `.spikes` entries
  (spike experiments, including the backpocket C# spike), the sibling scratch
  dirs `~/Projects/astrolabe-wt`, `astrolabe-review-20261101` and
  `astrolabe-session-20261102` (review/session evidence), hype-decomp, and
  hype-harness.
- **Kept but trimmed:** `output/demo-closeout-20261105` keeps `smoke/` (New
  Game smoke results), `tracked/` (the original patches), `user-data/` and the
  logs.

### Merges

None. No dev-copy change was both finished and absent from `main`. `b56a354`
is fully present in `main`. UnderSampled's font edit (`fixed_size = 21`) is already
in the current converter output; the file itself embeds game image data, so
only a manifest is archived.

### Checks

- All 22 `refs/keep/*` resolve, and 77 local branches remain.
- `git worktree list`: 24 entries (the canonical checkout plus the 23
  retained); `git worktree prune --dry-run` reports nothing.
- `git fetch origin` exits 0. Origin `main` is now `bf5707c` (UnderSampled pushed
  the three receipt commits).
- `godot/project.godot` sha256 is unchanged (`62979a26…`), and the index was
  empty throughout.
- `cargo check` was not rerun: no source was merged.
- Free space: 86,924,509,184 B before this run and 88,678,764,544 B after
  (+1,754,255,360 B). Most removed bytes were btrfs reflink-shared with kept
  copies, so the apparent size removed is far larger than the space freed.

## Checkpoint 3: consolidation pass (relocation authorized)

UnderSampled clarified that moving unique evidence and saves into the canonical
checkout is the intended way to finish. Payload from each remaining copy moves
by same-filesystem rename into `output/retired-development/<copy>/`. Moved
entries: TestResults, output, saves, validation, evidence, tmp logs and loose
files.

Then, inside the moved trees, cargo targets, `.godot` import caches, Wine
prefixes and generated Godot projects are pruned. Saves, `.sav` files and
notes-cited files are extracted from those first.

Free space at the start of this pass: 88,680,505,344 B.

## Checkpoint 4: payload consolidated

- **Moved:** 29 payload entries from the 23 remaining worktrees, by rename into
  `output/retired-development/<copy>/`. Each move was verified by
  inode/size/type listing.
- **Kept but not moved (proven byte-identical to canonical):** the saves in
  `.spikes/csharp-backend` and `.spikes/dialogue-pages` (both match
  `godot/game/saves`), and `.spikes/loading-vignette/reference/Savefile_EN.zip`.
  The loading-vignette and brigand-regressions saves are identical to each
  other but differ from canonical, so both were moved.
- **Extracted to `<copy>/_kept-from-pruned/` before pruning (15 files):**
  13 original-engine `.sav` from brigand-regressions' Wine prefix copy, the
  fork-first `original_save_import.json`, and the cited
  `newgame-camera-20261008/.../437.gd`.
- **Pruned inside the payload:**
  - 66 regenerable roots: 7 cargo targets, 1 Wine prefix copy and 58
    generated Godot projects. The 453 KB `location-title-evidence/preflight`
    project inside cited evidence was kept.
  - 167 GPU/Godot shader caches and compiled QA binaries.
- **Result:** the payload is now 2,201,444,924 B, and free space is
  98,285,907,968 B.

## Final result of the consolidation pass

**Only the canonical checkout remains.**

- `git worktree list` shows just `~/Projects/astrolabe [main]`.
- `output/worktrees/` and `.spikes/` no longer exist.
- `~/Projects` has no other `astrolabe*` entry.
- The Codex astrolabe dirs (`~/.codex/worktrees/d927`,
  `~/Documents/Codex/2026-10-03/task-2` and `task-4`, `2026-10-01/task`) are
  gone.
- The `hype-*` Codex dirs (hype-decomp C reconstruction work) and the
  pre-existing empty Codex task dirs were out of scope and left alone.

### Retired this pass, with payload consolidated first

- **23 registered worktrees.** 20 were removed non-force. `csharp-backend`,
  `loading-vignette` and `brigand-regressions` needed `--force`, because their
  only untracked files were Godot `.uid` stubs and a dangling `target` symlink.
- **2 clones,** `intro-music-source-20261008` and `manor-pickup-barrel-20261008`.
  Their reflog-only `e1ce333` is protected by
  `refs/keep/astrolabe-retired-20261113/clone-manor-pickup-barrel-20261008/reflog-e1ce33351dcd359cd13c462d3618b2057d0f26ff`,
  and the stash ref was verified equal.
- **11 unversioned `.spikes` entries.** Twenty hand-written source files are
  archived in [`archive-2026-11-13/spikes/`](archive-2026-11-13/spikes/README.md)
  with sha256. Logs, generated C# and port saves went to
  `output/retired-development/spikes-unversioned/`. Exports and caches were
  dropped (sha recorded). `godot-cs` was 268/277 byte-identical to
  `spike/csharp-ai-backend`.
- **3 sibling scratch dirs** (`astrolabe-wt`, `astrolabe-review-20261101`,
  `astrolabe-session-20261102`, plus `astrolabe-review-20261101.md`), moved
  into `output/retired-development/siblings/`.
  - The review copy's `tree/` was a full duplicate checkout with a copied
    `.git`. All its ref tips and reflog commits exist in canonical, and its
    disc copy matches canonical. Its 3 unique files were kept, and its 4 KB
    uncommitted diff is archived as
    `archive-2026-11-13/review-20261101-tree-wip.patch`
    (sha256 `5e3d0aaf…f174`). The rest of `tree/` was removed.
  - Inside the moved trees, 12 generated projects, a Wine prefix copy (its 12
    `.sav` extracted), 504 GPU caches and one 560 MB generated-content
    snapshot were pruned.
  - The symlink `astrolabe-session-20261102/base/generated` (into canonical
    `godot/generated`) was unlinked without being followed. Canonical
    `godot/generated` (510,347,522 B), `disc/` (574,130,595 B) and the
    original install were verified untouched.
  - `siblings/astrolabe-review-20261101/orig/local/` holds a copied Orrery
    `token` file. It was not read or printed, and stays in the ignored payload.
- **Codex `2026-10-01/task` cloud snapshot of `5047f3c`** (an ancestor of
  `main`):
  - the parts are byte-identical to `Astrolabe-5047f3c.tar.zst`;
  - all 12,335 archive members are byte-identical to its staging `tree/`;
  - every `tree/` file is in git history or identical to canonical, except
    `SNAPSHOT-MANIFEST.json`.

  The integrity, secret-scan, upload-diagnostics and manifest records went to
  `output/retired-development/codex-2026-10-01-astrolabe-snapshot/`; the
  archive, parts and tree were removed.
- **Codex `2026-10-03/task-2` workspace** (not a git checkout): moved to
  `output/retired-development/codex-2026-10-03-task-2-workspace/`. Its 4
  generated QA projects were pruned after 13 non-git files were extracted.

### Preserved payload

`output/retired-development/` (git-ignored) holds 27 copy dirs, 67,636 files
and 11,770,951,747 B. It contains:

- `MANIFEST.sha256` (67,598 files under 50 MB; the manifest's own sha256 is
  `0d8d8f0b…1321e`);
- `MANIFEST.large-files.tsv` (37 files of 50 MB or more, with sizes);
- `MANIFEST.symlinks.txt` (empty: no symlinks were retained).

Each copy's extracted saves and cited files are under its `_kept-from-pruned/`.
Every move was a same-filesystem rename, verified by inode/size/type listing.
Every deletion batch ran right after a self-tested guard: a `pgrep -a -x`
process check and a single-pass `/proc` cwd/exe/fd scan. It returned a hit
on its own cwd, clear for an idle path, and an error for a missing path.

### Notes

Fourteen notes citations of moved evidence now carry an inline
"moved 2026-11-13 to `output/retired-development/…`" pointer.

### Checks

- No source merge.
- All 23 `refs/keep/*` resolve, and 77 branches remain.
- `git fetch origin` exits 0; origin `main` is `bf5707c`.
- `godot/project.godot` sha256 is unchanged (`62979a26…`), and the index is
  empty.
- `git diff --check` is clean.
- Git ran an automatic repack during this work: 2 packs now, down from 8.
  `gc` was never invoked explicitly. Every commit at risk was protected by a
  keep ref first.

### Free space

- Start of this pass: 88,680,505,344 B. End: 115,910,275,072 B, so this pass
  freed 27,229,769,728 B (25.36 GiB).
- Cumulative since the 75,398,234,112 B baseline: +40,512,040,960 B
  (37.73 GiB).
- The removed apparent bytes were far larger than this, because btrfs
  reflink-shared extents are only freed when every referencing copy is gone.
  The kept TestResults, saves, takes and Orrery evidence still share extents.

## Integration pass (UnderSampled: bring material usefully into the project)

### Source: assessed, none needed merging

Every preserved source delta was compared, line by line, against current
`main` (interface 101, schema 75):

- **`b56a354` armor/AI:** all of it is already in `main` (accepted).
- **Intro-camera clone commits:** superseded (accepted).
- **`new-game-load-game` WIP:** its residual item-0 balance and
  settings/controls lines are implemented in `main` in a later form
  (`item_zero_balance_preserves_an_explicit_zero`, `4b37199` Controls page).
- **`manor-pickup-barrel` stash** (interface 73, schema 56): `main` has the
  same AI ops (5,38)/(5,40) as `WaitBoolean`/`WaitInteger`, plus
  `DisplayPickup`, `SetStockCount`, picking bounds and contact sectors.
- **Review `tree/` diff:** its optional Cond123 operand is in `main` as
  `ActionFinished(Option)` (`12a23f7`).
- **`hitch`/`regen-godot` `.gd` edits:** temporary profiling counters on older
  code, whose fixes are in `main`.
- **`c11dc5e` testkit crate:** superseded by Orrery (`392e66a`).

So no source commit and no `cargo check` this pass. The `--aim` WIP and the
C# spike stay archived and inactive.

### Research folded into maintained docs and notes

- **`notes/hype-publication-evidence.md`:** gained a "Checkpoint findings
  restored from 2026-09-21" section with the three sections that only existed
  in the unmerged `c11dc5e`: the stopped local actor-guard diagnostic,
  capture-local identity and lifetime, and the post-gameplay raw transform
  profile. Provenance and the testkit-to-Orrery caveat are included.
- **`notes/review-and-sessions-2026-11-01.md`:** the 2026-11-01 to 11-04
  review/session log, previously only at `~/Projects/astrolabe-review-20261101.md`
  with none of its 164 substantive lines in `notes/` or `docs/`, is now a dated
  record. It is linked from `notes/README.md` and `notes/remaining-work.md`.
- **`docs/astrolabe/godot-project.md`:** gained "Measured loading and
  frame-time costs", a cause/resolution table plus the remaining Load Game cost
  breakdown from those sessions. Every cited fix commit is in `main`.

### Fixtures usable through existing commands

- `reference/save-fixtures/` (new git-ignore rule) holds the three unique
  original-engine slots, hash-deduplicated from 25 recovered slot copies.
  Every other copy was `Savefile_EN.zip`'s `SaveGame0`.
- Each fixture was imported with the existing
  `astrolabe import-save … --output <scratch>`. The canonical
  `godot/game/saves` was checked unchanged afterwards.
- Results:
  - **Brigand slot:** decodes as level `brigand`, with no Godot state yet.
  - **Both Manor slots:** restore in the Godot route.
- They are documented in `reference/README.md` under "Additional local save
  fixtures". The gate and tests are not rewired, so no behavior changed.

### Evidence organized by feature

- `notes/README.md` now has a "Local evidence index": a feature → local
  evidence path → citing note → origin branch table for every cited artifact.
  The paths were checked to exist.
- The 14 inline "moved 2026-11-13" pointers from the previous pass remain.

### Not integrated, and why

- **Readable-C reference:** already migrated into hype-decomp, whose
  `evidence/migration-summary.json` names the old worktree as
  `original_artifact_root` (now under `output/retired-development/`).
  hype-decomp was left untouched.
- **Uncited run outputs** (worktree TestResults, supervisor logs, converted
  Rete and texture dumps such as `hud-artwork/evidence` and
  `raw237…/material-inspection`, Codex d927 TestResults, spike run logs): kept
  as provenance in `output/retired-development/` under its manifest. They
  support no maintained claim, and the Rete and texture dumps are regenerable
  from `disc/`.

No copies were left to retire.
