# Zephyrus development-copy retirement (2026-11-13)

Stephen asked to keep only `/home/stephen/Projects/astrolabe` and retire the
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
is fully present in `main`. Stephen's font edit (`fixed_size = 21`) is already
in the current converter output; the file itself embeds game image data, so
only a manifest is archived.

### Checks

- All 22 `refs/keep/*` resolve, and 77 local branches remain.
- `git worktree list`: 24 entries (the canonical checkout plus the 23
  retained); `git worktree prune --dry-run` reports nothing.
- `git fetch origin` exits 0. Origin `main` is now `bf5707c` (Stephen pushed
  the three receipt commits).
- `godot/project.godot` sha256 is unchanged (`62979a26…`), and the index was
  empty throughout.
- `cargo check` was not rerun: no source was merged.
- Free space: 86,924,509,184 B before this run and 88,678,764,544 B after
  (+1,754,255,360 B). Most removed bytes were btrfs reflink-shared with kept
  copies, so the apparent size removed is far larger than the space freed.
