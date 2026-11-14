# Process review, 2026-11-14

A review of the plan, checklists and working process against the goal: a
faithful port of the whole game to Godot that stays native and editable. Each
finding names what was changed, or what is left for UnderSampled to decide. Keep this
note short; when a finding is resolved, delete it.

## What is sound and stays

- The converter writes ordinary Godot assets (text scenes and resources, real
  images, readable GDScript), and the manifest proves what is fresh. Generated AI
  scripts read as code, with typed exports per designer variable.
- Stand-ins are named, counted and findable; behavior departs from the source
  only with evidence or a stand-in row.
- Static-first tracing, commits that say which original function was read, and
  one change through parser, encoder, walker and emitter with a codec round trip.
- Behavioral parity, not simulation parity.

## Findings

1. **"Supported level" had no definition.** The Manoir checklist is generated,
   Brigand's is kept by hand, and the other 35 levels had nothing. "All 37
   convert" was true once at `5392f91`, in a throwaway project.
   - Changed: [level status](../../docs/astrolabe/level-status.md) defines the
     rungs (converts, loads, starts, linked, played, compared) and is generated
     for every level by `tools/level_status.py`.
   - Changed: every level is converted into the one `godot/` project by
     `tools/port_levels.py`, so the project, the status table and the AI
     inventory come from one converter build.

2. **The full-game ranking was expensive, so it went stale.** It needed a serial
   conversion of 37 levels (about 13 minutes each on Sandbox) into a second
   project. After each port the document listed itself as stale.
   - Changed: conversions stage in parallel. The converter takes a publication
     lock, and a batch imports the destination once (`ASTROLABE_DEFER_IMPORT`).
   - Changed: `port_levels.py` writes the logs and results table that
     `full_game_ai_sites.py` and `full_game_ai_doc.py` already read.
   - Working rule: port AI entries in batches, then regenerate every level once
     and refresh the inventory, rather than regenerating two levels per commit
     and leaving the rest behind.

3. **The merge rule could not be followed.** `plan.md` rule 1 and `AGENTS.md`
   require `tools/gate.py`. Its route check is the paused route bot, its original
   check needs the Zephyrus Wine harness, and its save fixture is not in the
   repository. The gate was last run before 2026-11-05.
   - Changed: the documents now say which checks can run where, and name the
     merge checks used meanwhile: `cargo check --workspace --all-targets`
     (repaired; it had been red in `crates/orrery/tests/comparison.rs`), the New
     Game smoke, and the level smoke for the levels a change touches.
   - Not changed: the gate itself. Replacing its route check with something
     that is not the bot is UnderSampled's decision (see "For UnderSampled").
   - The gate also covers only the Manor and the walk to Brigand. A full-game
     gate needs a per-level start, which the developer start now gives.

4. **The session and saves are Manor-shaped.** `game_session.gd` hard-codes the
   Manor scene, its gate actor and its start fixture; `prepare-game` accepts only
   `manoir`; the native save is `manoir-save-v1.json`, and every other level
   shares one `travel-save` slot with no per-level history. This is the largest
   structural gap between "two levels" and "the game".
   - Changed so far: a developer start (`ASTROLABE_START_LEVEL`) enters any
     converted level the way the source's plain map change does.
   - Open, ranked high: one save format for every level (per-level records and
     level history, the `travel-save` follow-up), with the Manor as one case.

5. **Checklists mix three kinds of fact.** A box can mean "the converter
   handles it", "a run showed it once at some commit" or "compared with the
   original". Results from 2026-11-03 runs are still listed as current.
   - Working rule: a checklist line that cites a run names the commit; the
     generated tables (level status, AI inventory) carry their commit in the
     header and are regenerated, never edited.

6. **Document drift.** `AGENTS.md` "Current state" still described the first
   Rust slice. The gate was "about two minutes", "about five minutes" and "ten
   minutes" in three documents. `stand-in-priorities.md` called hype-decomp
   read-only; it is writable, and clean rewrites of bodies read for port work
   are committed there. `notes/remaining-work.md` is mostly September material.
   - Changed: those statements are corrected in place.

7. **Guards are the largest unknown, and the least visible.** About 98,000
   compiled guard sites exist across the game, against about 2,300 stand-in
   sites. In the game a guard logs and continues, often with a null value
   (`undocumented-adaptations.md`, item 5). Most are validity checks that never
   fire, but nothing separates those from the ones that do.
   - Changed: the level smoke runs in collect mode, so guards that fire in a
     level's first seconds are listed per level.
   - Open: collect-mode results from real play need UnderSampled's routes or takes.

## For UnderSampled

- **Gate.** Either keep the gate as it is (unusable until the bot design is
  settled and a save fixture is on Sandbox), or let its route check become the
  level smoke of the Manor and Brigand plus the controls probe from a save.
  The second gives a gate that runs on both hosts; the cost is losing the walk
  to the exit until the bot returns.
- **Save fixture.** Copying `reference/Savefile_EN.zip` (and any Brigand saves)
  to Sandbox unlocks Load Game, the controls probe and save work here.
- **Sound.** Sandbox has no audio output, so mixing work here can only be
  static. It was ranked below multi-level for that reason.
