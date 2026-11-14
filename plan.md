# Astrolabe plan

**Make a tool to repeatably port this OpenSpace game to Godot.**

This replaces the parallel roadmap of 2026-09-27. The earlier plan, including
its milestone detail and format matrix, is in
[notes/historical/plan-2026-10.md](./notes/historical/plan-2026-10.md).

## Direction

**Carve out the major systems and placeholders first, then fill them out,
approaching game parity.**

Every major system gets a real place in the running game early, even if what
fills it is a guess. Then the guesses are replaced in order of what they block.
The game runs throughout, so problems show up when they are made.

Not everything can match the original on a different engine, and things that
merely don't quite match can wait. The big things must work: the frame rate
holds, the AI scripts fire, and the game can be played from start to finish.

Four working rules follow:

1. **Run it.** Work is merged only after the [merge checks](./docs/astrolabe/testing.md#merge-checks)
   pass: the [gate](./docs/astrolabe/testing.md#the-merge-gate) where it can run,
   and otherwise the build check, the New Game smoke and the level smoke, with
   the gate's missing coverage named. Long stretches of static-only work are how
   Cond123 stopped the player without anyone seeing. A check of real source
   behavior was one memory scan away.
2. **Keep the gate cheap.** A full behavior suite once took so long and ran so
   constantly that progress stalled. The gate has three checks and a ten-minute
   cap, and runs at merge points only. Its game checks start from a loaded save; the
   intro runs with the full route. A new check replaces an old one. Broader
   evidence lives in `tools/test.py`, which is run when it answers a question.
3. **Guess in the open.** An unsupported call gets a
   [stand-in](./docs/astrolabe/stand-ins.md): a documented guess at what it
   should do, tracked until game-accurate behavior replaces it. Silent no-ops
   are not allowed. Tests stay strict.
4. **Ask the original.** The game's data and live memory are very close to each
   other, and Orrery reads the running game through Astrolabe's own parser. When
   a new parser or behavior assumption matters, check it against live memory or
   a live run before relying on it. "If you don't know how a bit is used, you're
   just guessing."

Gameplay aims for behavioral parity, not exact simulation parity. A player should see the
same rules, odds, timings and collision outcomes, verified against the original through
Orrery, takes and resync, while gameplay uses native Godot RNG (with the original's
distribution), physics and numbers. Exact simulation parity would be a separate target,
not a toggle ([variants](docs/astrolabe/variants.md)).

## What stays and what waits

These stay: the Rust converter, its OpenSpace, Rete and Godot adapters around
one model, native Godot output, compiled AI (never an interpreter or a rebuilt
OpenSpace runtime), and honest scope in reports.

These wait, because none of them makes the game more of a game yet:

| Effort | Status |
| --- | --- |
| Byte parity | Keep as a very quick coverage signal, never a gate. It shows which bits we do not understand yet. |
| Rete coverage | Grow only as the game needs it. |
| OpenSpace reconstruction | Deprioritized. |
| Recording and replay infrastructure | Paused. Targeted Orrery state checks replace it for now. |
| The BDD gameplay suite | Parked. Its harness has its own startup path, which no longer matches the game. Port it only if it can stay cheap. |
| Exact visual and timing parity | Later, except where it hides whether something works. |

`hype-decomp` has no workstream of its own; it is consulted for a specific
blocker. When port work reads a recovered body, its clean rewrite is committed
there.

## Milestones

### 1. Restore the signal: done

The suite builds and selects again, Cond123 is fixed, Load Game survives a jump,
the gate exists, and fatal unsupported calls have stand-ins.

### 2. The manor plays on the machine it runs on: done

The player can start, fight and move through the manor at a usable frame rate
with a default launch, and Load Game loads a real save.

Done:

- A default launch uses the Intel GPU and holds 60 fps. The stall on every action
  change is gone. Occasional long frames remain.
- `astrolabe import-save` converts a real `SaveGameN` slot to a named-key Godot
  file, and Load Game restores from it, including every actor field it can apply.
- F5 and the save lectern save, including from New Game after the opening.
- `tools/behavior_compare.py` and `tools/actor_compare.py` test keys and actors
  against the running original. `docs/astrolabe/manoir-checklist.md` has results.

Four component tests still fail, listed in notes/test-triage-2026-11-02.md. None
blocks play, and they carry into milestone 3.

### 3. The manor is a level

Gates and keys, Gogoud's progression, damage, enemies, death and the level exit,
through compiled AI and native systems. Replace stand-ins in order of what blocks
play, starting with camera, inventory and regeneration calls.

Compare with the original through targeted Orrery state checks, one per question:
the same key press in both engines, then the action and behavior sequence. A live
AI-tree dump through the shared codec, to diff against the disc parse, would help
most. The original only runs AI for actors near the player, in active sectors,
while the port runs them all; add that when it starts to matter.

### 4. A second level

This tests whether Astrolabe is a tool or a manor port. Convert another level,
list what breaks, and carve out the systems it needs. Level transitions belong
here.

Brigand now converts beside the manor and plays from the tunnel exit through
its arrival dialogue to player control. Of 4573 shared files, the only conflict
was level-owned pickup data in the Fix catalogue. Saves there are a documented
stand-in; its AI stand-ins are next.

### 5. The whole game

[Level status](docs/astrolabe/level-status.md) is the checklist for this
milestone. It is generated, and it keeps six facts about each level apart:

1. **Converts**: the converter finishes the level.
2. **Imports**: Godot imports and builds it with no errors, in the one project.
3. **Loads**: the real session opens it and reaches player control.
4. **Starts**: its Brains run without the main actor stopping or script errors.
5. **Linked**: its entrances and exits resolve to converted levels and markers.
6. **Played** and **compared**: a level checklist like the Manor's, then the
   original through takes or Orrery.

Work the levels up these rungs together. After a batch of ports, regenerate every
level with `tools/port_levels.py`, refresh the status table and the
[AI inventory](docs/astrolabe/full-game-ai-sites.md), and take the next items by
how many levels they unblock.

The session still assumes the Manor in places (start fixture, save file, the
single `travel-save` slot elsewhere). One save format for every level, with
per-level records and history, is the main structural item.

Variants (parity, presentation, control schemes, modernization) follow
[docs/astrolabe/variants.md](docs/astrolabe/variants.md).

Remaining levels, cutscenes, UI flows and the remaining systems, then fidelity:
the discrepancies that matter, visual parity, and timing. Recording and replay
return here if they are worth their cost.

Side-by-side video milestone (UnderSampled, 2026-11-03). Span: UnderSampled's linear take
`*-linear-brigand-20261102` from New Game to the toras (level 3) load at
about 650 s; the return to Brigand, the respawn farming and the race are out of
scope. Method: a closed-loop route bot drives the port along the take's path and
actions (position waypoints, facing, attacks, jumps, menu actions, dialogue skips,
timed to the original), not raw key replay and not teleport resync. Ready when that
bot gets from New Game to the toras load without teleports or stalls. Then: an
H.265 MKV of the original over that span (the take's own capture if publish
quality, otherwise a fresh replay into a disposable original), an H.265 MKV of
the port driven by the bot, composited side by side, synced and labeled, with the
port's audio only. Building the bot is the next round after 2026-11-03's.

Status (2026-11-03, round 2): `tools/take_route.py` plus the route bot's `follow` step.
From New Game it follows the take to the Manoir exit gate (about 298 s): intro, barrels,
mannequins, crossbow, Gogoud's dialogues, the bridge potion (pickup lock fixed: two-page
style-5 messages now export) and the key chosen in the inventory by item identity. Open:
the key use at the exit gate does not fire (Hype reaches the gate late, so the take's Space
lands elsewhere); the barrel hit that opens the mannequin door is still timing-sensitive
(one run in three stalled there); the save-point menu is not ported (the bot quick-saves);
Brigand and the toras load are unreached.

First step (UnderSampled, scheduled after the 2026-11-03 round): convert every level,
then build a full-game priority checklist that ranks unsupported or stand-in AI
entries, record types, byte-coverage gaps and systems by how many levels and
sites use them. Every level converts; the ranking is
[full-game AI sites](docs/astrolabe/full-game-ai-sites.md) and the per-level
state is [level status](docs/astrolabe/level-status.md).

Baked lighting from the level files (per-instance radiosity colors today; no
lightmap textures have turned up) stays a proper optional layer: imported as
real Godot data, on for the original look and off for Godot's modern lighting,
behind the existing `astrolabe/rendering/parity_lighting` switch. It is never
dropped. Textures are already real files: base PNGs import normally and source
mip chains are DDS files Godot loads directly.

## Working loop

1. Pick the thing that most blocks play.
2. Give its system a real place in the game, with a stand-in if needed.
3. Check any new assumption against the original.
4. Run it, then run the merge checks at the merge.
5. Record what is guessed and what is known.
