# Review and working sessions, 2026-11-01 to 2026-11-04

This is the running log Claude Code kept on Zephyrus from the 2026-11-01 review
through the 2026-11-04 overnight checkpoint, brought into the project on
2026-11-13 from `~/Projects/astrolabe-review-20261101.md` (sha256
`7536a49b3601cc60…`). It is a dated record: its status claims, commands and
budgets are as of each entry. The summary state is in
[remaining work](remaining-work.md#state-on-2026-11-01); the measured load and
frame-time causes are folded into
[Godot project structure](../docs/astrolabe/godot-project.md#measured-loading-and-frame-time-costs).
Paths under `astrolabe-review-20261101/` and `astrolabe-session-20261102/` now
live under `output/retired-development/siblings/` (see the
[local evidence index](README.md#local-evidence-index)).


Progress log. Assessment only: no commits, no source changes.

- started: surveying repo
- finding: `disk/` does not exist; repo has `disc/`. Using --game disc.
- guard: tools/suites.py auto-enables original-game tests via hype-harness/local/config.json. Passing --original-config /nonexistent so nothing launches Wine/the install. Those tests report unavailable (not a code failure).
- guard: TMPDIR pointed under ~/.hermes; overriding to ~/Projects/astrolabe-review-20261101/tmp. Logs go to .../runs, so generated output is measurable.
- baseline disk: astrolabe 507G (output 211G, TestResults 217G, target 76G), 95G free on /home.
- note: orrery mcp daemon pid 1881 (target/release/orrery) already running; leaving it alone.
- BLOCKER: suite build failed: tests/ui.rs:173 E0599 (Option<String>.chars). nextest uses --all-targets so every area is blocked at HEAD.
- tree: reflink copy at astrolabe-review-20261101/tree (no output/TestResults/target-debug, no hype-harness sibling). Only delta vs repo: tests/ui.rs:173 compiles Option text. All suite results = HEAD+uncommitted edit+this one-line test fix. Repo itself untouched.
- BLOCKER 2: manifest lacks 2 model::camera::tests; supervisor refuses unclassified tests. Patched in tree only (classified like sibling camera unit tests). Forced rebuild so CARGO_MANIFEST_DIR paths point at tree, not repo.
- evidence: 172 supervisor reports in TestResults: 42 passed/100 failed/30 not_run; zero full local/release runs. Static-only commits since ~Oct 4; single real session 2026-10-09 FAILED at World154 magick guard (fix proposed, never applied?). Seconds-per-frame gameplay reported by UnderSampled; fixes shipped with no measurement.
- generated: 100.8k lines GDScript manor; fix/28.gd (player) 1.9MB; 8316 guard sites of which 150 are true compile gaps across 35 ops.
- full local suite done: 3019s; 372 pass / 40 fail / 19 unavailable (original game, deliberately). All 7 Godot gameplay BDD scenarios fail. Triage in progress.
- probe/play_probe.gd: real bootstrap route + physical keys; headless first, then GPU.
- KEY: real Load Game route works, ready in ~13.7s headless, Left turns Hype. First Up press: fix:/ai/models/28 Brain dies with "source AI script could not be typed: AI child indentation differs at node 6". Player has no control afterwards. Game unplayable at HEAD. Headless perf ~145fps p50 7ms (physics spikes up to 165ms).
- root cause of dead player: commit 9bf30be (2026-10-09, static-only batch) made Cond123 operand mandatory in src/openspace/ai.rs:1420; real fix:/ai/models/28 has Cond123 with no child, so 19 rules across models fail typing incl. walk behaviors. Unit test turn_tests catches it, never run.
- GPU (gamescope headless, RTX 5080, GL compat): Load Game ready 16.8s, 60fps vsync, p95 ~30ms, draws 550-3000. Screens look like the game. New Game headless: ready 13.2s, Hype Brain dies during opening at same error; intro never finishes in 240s. 2 of 71 Brains stopped.
- next: disposable tree patch making Cond123 operand optional, regenerate, retest.
- with Cond123 tree patch: Load route: Hype turns, walks 8.3 units/3s, Brain alive, 60fps; 3 of 71 Brains stopped (437 op153, 779, 816). Manor regen 195s.
- with Cond123 tree patch: project's own godot/tests/new_game_intro_acceptance.gd PASSED on GPU (201s; 8/8 dialogues, camera 3/6/0, letterbox on/off, handoff, ArrowUp moved 1.5). 1 of 71 Brains stopped (fix:437 op153). First-ever pass of this route per notes; with Dummy audio and no comparison to original.
- rerunning full suite on patched tree for failure classification.

## Final state of the review
- HEAD+1-line test fix+manifest: 372 pass, 40 fail, 19 not run (original game, deliberately), 3019s. Report: astrolabe-review-20261101/runs/local-full.log.json
- +Cond123 throwaway patch: 371/41/19, 3076s. Fixed 0 suite tests, though the game went from dead player to intro acceptance passing. 2 turn_tests still fail only because the throwaway patch does not round-trip; native_source_fades failed in this run only (flaky or order-dependent, not investigated).
- Real route on patched copy, RTX 5080: New Game acceptance PASSED 201s; load ready ~15.6s; walk, run, turn, sword draw and swing, inventory work at 60fps. Jump (Ctrl) kills the player Brain at the particle enable guard (cause inside set_generator_enabled not traced). F5 save: no save file found, unconfirmed. Crossbow, Fire, damage, audio, comparison with original: not tested.
- Default `--local` budget is 1800s; a full run needs ~3050s, so the documented command would time out.
- Repo unchanged except UnderSampled's new_game.rs edit; target/validation rebuilt. Nothing touched the install or Hermes data (one exception: harness task output logs live under ~/.hermes/cache/scratch by Claude Code default).
- Generated: 9.7G apparent in astrolabe-review-20261101, about 1G real (free 95G -> 94G; reflinks). Safe to delete.
- Probe and evidence: astrolabe-review-20261101/probe/, screenshots in p-new, p-controls2, accept.

## Addendum: Orrery hookup check
- sandbox: reflink prefix at orig/local, private orrery on 18767, baseline install hashes in orig/install-before.sha; daemon 1881 untouched.
- Cond123 ground truth: live memory scan of 140MB rw heap in sandboxed original (manoir save): 30 valid Cond123 nodes at indents 2-5, 0 with a child operand. 9bf30be assumption contradicted.
- Hookup works: orrery crate links astrolabe; typed reader decoded live actor in sandbox via ReadMemory. Daemon 1881 binary is from Sep 29, stale vs HEAD; used private build on port 18767 instead.
- comparison_original PASSED in 27s (88s with rebuild): 8/12 fields matched, 0 different, 3 unavailable, 1 unsupported, for main actor, family, action 47, on direct and reopened Rete; deliberate speed edit detected (31 vs 30).
- Original jump: action 47 -> 2 -> 47; normal 4 -> 21 mid-air; idle later shows previous normal 102, so original passes through 102 alive. Port dies there on the Load route only: New Game route survives Ctrl with Brain running (normal 0 selects the particle generator; Load enters at normal 4 and skips it). Jump guard = save-restore gap, not jump.
- Limits: 00535410 and 00542340 absent from raw Ghidra index; no-operand self default is inferred. Orrery has no live AI-tree dump or particle-state read; Cond123 check used raw byte scan.
- Install hash check: 987 files identical before/after. Saves untouched; daemon untouched; repo unchanged. Sandbox used only reflink prefix copy. Disk: orig ~1G apparent incl 134M mem.pkl.
- Recommendation change: M2 gate = intro acceptance + controls probe + comparison_original, ~5 min, run at merge only, fixed size; don't port the 7 BDD scenarios yet. M3: state checks via Orrery instead of recordings.

## Implementation phase (UnderSampled go-ahead)
- branch play-first-gate; Cond123 now Option, Rete 64; hype-ai-api.tsv lists Cond123 with empty signature (corroborates live).
- stand-in system, restore hook, controls_probe, tools/gate.py added; running first gate.
- committed 6 commits after watchdog kill; intro gate check had passed in killed run
- default launch GPU: desktop GL resolves to Intel Arrow Lake (Mesa); all earlier 60fps numbers forced NVIDIA. Intel measurement pending.
- Load: no .sav read at runtime. `astrolabe import-save` writes local ignored godot/game/original_save_import.json (2 actors), Load applies english_save_manoir.json fixture plus that overlay, or native slot user://manoir-save-v1.json.
- gate run 3: intro PASS 203s, original PASS, controls failed only on run distance (walled yard); probe now compares peak speed. Intel Load (default GPU): controls pass, load 16.1s, median 16.6ms, p95 60ms.
- Intel New Game: 212s to handoff, median 16.6ms, worst window 34fps, worst frame 847ms. Fire with no spell: Normal 12 and magick guard (candidate stranding).
- GATE PASSED 318s at f55657c: intro 203.8, controls 32.1, original 81.7 (first-run rebuild)
- Final: branch play-first-gate. Gate PASSED 318s at f55657c. Later commits touch docs and tests only (stand_ins.rs test string).
- Focused --area source --area ai --local (287 selected; 7 unavailable, original game): 258 pass, 29 fail before test-expectation fixes; 5 of those fixed afterwards and rerun, so 24 expected; native_source_fades is intermittent. turn_tests fixed.
- Fire on New Game no longer strands Hype (Intel run). Load split: 71 AI scripts 2.0s, level resources 10.9s. Guards ~40% of generated AI bytes; rewrite not worth it now.
- Cleanup: 29 cargo target dirs under output/ plus target/debug removed; list in cleanup-removed.txt. Free 91G -> 150G (59G real). Kept: all TestResults, recordings, orrery-runs, worktrees, savegame-investigation.
- Install hash unchanged (987 files) after gates.

## Milestone 2
- UnderSampled: saves = converter to Godot key:value format proving meaning of each key; merge to main; work on main, no branches.
- merged play-first-gate to main after clean gate; working on main now
- Overnight goal (UnderSampled): fully working Manoir; checklists (asset schema, save fields, AI functions, behaviors tested against Orrery) plus fidelity. Haiku subagents for Orrery/Godot runs. Commit to main.
- Converter: SaveGame0.cfg 1534 records: verified 5, source 627, unknown 902, unmapped 0. Format: ConfigFile.
- behaviors first pass: original spends first seconds after load in entry sequence actions 343,322 normals 16,91,4 ignoring keys; port skips it. fire_cast probe produced nothing.
- behaviors: 9/11 match Orrery after entry fix; sword/crossbow attack go to normal 81 instead of 29/17 (bug).
- attack bug root cause: checkpoint model 348 opens lectern (normal 81) when dist<2. Original after load y=27.49 (checkpoint-2.0), save matrix y=28.51. Port used matrix. Fix: original saves place Hype as measured live.
- gate PASSED 325s at 099a776; 11/11 behaviors match; test triage delegated to sonnet agent; sound/hitch work next.
- hitch: stop() cleared mixer cache, 60ms each action change; fixed, Intel p95 ~18ms. worst: model 1290 200ms once.
- compare (cam/timing): 10/11 sequences; walk 3.01/2.94, run 3.15/3.13, jump rise 2.42/2.57, camera offset within ~0.1 while moving.
- actor compare: 71 compared, 56 same normal, 70 within 1 unit; 105 not found live. Diffs: barrels, lever, flask etc: world state in save unapplied.
- Load applies all actor records (450 applied, 227 skipped); latch rule for active; actor compare 58/71 same behavior.
- Remaining actor diffs: original only runs AI in active sectors near player (barrels at normal 0 far away are correct there); port runs all. Fidelity gap: sector activation.
- interaction compare: lectern: both reach normal 81, orig then action 270 and menu, port none. Original blocked at y=28.5 by lectern, port walks through (actor collision missing). Flask script normal 4 in orig, 0 in port.
- actors solid (Hype stops y=28.5 as original); flask normal 4 action 6 matches; save stand-in saves.
- guards continue in game (strict returns); lectern full sequence 270,273 and saves.
- gate PASSED 384s; visual compare: framing matches; Hype overbright (global ambient vs per-sector); HUD key/gauge missing; lighting and HUD delegated.
- flask pickup works via probe; gold in save already collected.
- HUD: selected object key drawn at source position; stone panel pending (needs reader change). Hype contact sector null blocks all fight contact: fix pending after lighting commit.
- Hype sector located at session start: sword hits mannequin; barrel recoil. Lighting agent ambient in progress.
- Lighting: Hype ambient from sector type-4 lights x2: tabard (69,113,128) vs original (88,117,127), was (186,235,223). Global, follows Hype.
- Frame-zero cue fired twice after hitch fix; fixed via update_only seek.
- level exit to unconverted level returns to menu with message (committed f11e214, needs gate after agents).
- Triage: ~20 tests fixed/rewritten, none deleted; 3 files missing from export lists (save_file.gd, settings_menu.tscn, hud_slots.gd) were the biggest cause. Remaining: audio 4 (agent working), det==0 log-strict 6, crossbow free flight cleanup.
- GATE PASSED 381s at bd64b78 (all features). Running final orrery rerun.
- final compare: 13/15 sequences (2 partial are sampling artefacts), actors 60/71 same behavior, 70 within 1 unit, 0 stopped.
- Audio 4 fixed (89580e0). det==0 = zero-scale animation channel.
- MILESTONE 2 closed. Gate PASSED 324s at the transform fix. Remaining failing: 4 component tests plus parked BDD; see notes/test-triage-2026-11-02.md.

## Milestone 3
- step1: new_game test fixed (stale marker, teardown microphone guard). route_bot added.
- route: bot reaches training; Hype n49 waypoint walk overshoots, Gogoud n26 waits. Bot polishing stopped per steer; teleports.
- route: waypoint value typed, motion binding fixed: training approach, dialogue gogood_master_mannequin01, control return, Gogoud stage 14.
- known intermittent: Gogoud handover race 1 in 6 after teleport (Hype n48 not n49); dsg_62 timing. Parked.
- Route: sword stage complete from native handoff save: both arms, spin sequence, mannequin stage 4, Gogoud dialogue mannequin02. tools/routes/training_sword.json (zones at +-1.2; aim -40.5 and -43.6).
- route blocked at stage 2: New Game has no selected spell in port. Checking original.
- original New Game inventory empty, weapon -1, Fire selected: port now matches. Stage 2 is crossbow; ammo via talking to Gogoud.
- Talking to Gogoud at stage 2 grants crossbow, 10 bolts via i_Event_Fleches.
- BUG: exact float compare of untimed end time failed every item popup: soft-lock. Fixed.
- Step 2 interim: training sword done, crossbow grant done; bolt dies 100ms after firing. Remainder delegated to one sonnet agent.
- step3: Fire gap is action 271 (port -2.35/1000ms vs -0.4/530ms); backstep action 40 0.28 vs 0.09.

## Step 3: Fire and backstep gaps (2026-11-02)
Measurement artefact in the original, not a port bug. fire_repeat casts three times in one run: original 271 moves -1.19, -1.22, -1.87 (stalled frames, position frozen ~350ms on cast 1, smooth by cast 3), port -2.33 each, clip -2.94. Backstep original has a 1071ms sample gap at scenario start, covering the 96/36 entry. In fire_cast the same 96-36-40 walk matches (0.93 vs 0.92). No fix. Scenario fire_repeat added.

## Step 4/5 interim (2026-11-02 05:05)
Modulus and Inv_Unselect compiled, committed 7036b19 (SCHEMA 67, INTERFACE 90); generated output needs a regen once the route agent stops using godot/. Regen copy at regen-godot proved Modulus: life and mana tick when dsg_132 mod 40 hits. Stand-ins for FindObject, RemoveObject, AddGold are cheats only (model 535); IsValidWayPoint reads a value set by model 195 save/restore; NextSpell has no effect with one spell. Camera procedures remain stand-ins: follow is within 0.05-0.3 of original when settled. Lighting at the save spot is close to the original; the old bright shot predates sector ambient. Distant land band at the horizon is blue in port. Audio has no capture tool; mixer is a source-word port. Save field naming delegated.

## Route interim (2026-11-02)
Crossbow first arm registers. Stairs snap (3eb77a2) fixed the behavior 48 handover: 8 of 8 runs. Save unknowns 573. Stage-by-stage route work continues in a new agent: crossbow arm 2, magic, key, gates, damage, death, exit.

UnderSampled: no per-stage parity scenarios; Orrery only when needed to settle a behaviour. Exploratory placement in the disposable original was dropped and left no repo change. For later, if ever needed: writing the transform alone does not stick; the engine rebuilds it.

Gate restructured: controls, route (save_exit), original; 111s. Intro via route_check --full.

Placement in the original works: heap scan (26 copies, 15s), write_memory_batch in one pause. Far targets fall, behavior 16 recovers at about (-47,122,17), second placement holds. Port has heading difference on training_walk. Original has fall recovery at z about -36 via behavior 93 then 16/30; check the port.

## Session 2026-11-02 (afternoon)
Step 1: Global (fix perso 15) was a plain Node3D with automatic=false, so its AI never ran; fall recovery stuck in normal 2 and no damage. Now a real actor with emitter and main actor (INTERFACE 91). fall_bridge and fall_near_pont04 match the original: 93, 94, 16, 96, 4; life 50 to 49; same recovery spot. Work dir ~/Projects/astrolabe-session-20261102; disposable prefix stays astrolabe-review-20261101/orig/local.
Step 2: route_check --full all ok first attempt (12 stages incl intro).
Step 3: original intro captured (tools/intro_compare.py, 1 Hz; 35 Hz sampling slows the game 2.4x). Sequences, camera shots and final state match. Fixed: Gogoud had no dynamics so his walk-off finished instantly; empty object HUD frame hidden. Open: voice waits 1.1x longer in original (Wine audio suspected; clips play true length in port); Hype 0.86 higher before the transformation, unseen. Oct 3 report failure was only the recorder rejecting ffmpeg exit 0.
Step 4: recording reviewed, no launches: ready for inputs; see final report.
Step 5: fall death proven to game over (fall_death); game-over hold needs rendering, headless stalls by design. Barrels proven in port, not compared (training yard placement doesn't hold). Mixing measured for the first time: non-eligible Micro (cameras) holds its selected pose, INTERFACE 92, fixes silent gogood_texte1a. Next: background -9 dB between intro lines; camera procs 4-153/143/154/150/175 need typing and semantics from 00546510, 00547620; session_replay needs re-basing on manoir entry before UnderSampled's route.

## Session 2026-11-02 (second round)
1 replay anchored on menu and manoir entry; full recording needed. 2 full route ok. 3 ChangeAngle, ChangeDistance, getters real (78a8f4f), 105 stand-in sites left. 4 sector activation tried, reverted (Hype stuck in n48 on save_exit; actor match no better). Collision lists also per sector: why placement falls. 5 Fire cast sets dsg_32, dummy skips damage: source-settled. Yard unreachable by placement. 6 bed -42 dB: music within 2 dB, ambience -65/-73, source unknown. Actors dark in cutscenes: tried ambient follow, omni_attenuation 0, per-pixel: no change, reverted. Next suspect 8 lights per object in compatibility.
7 save_diff route step: 224 of 226 saved dsg match after load. dsg_37 is a lectern transient. dsg_17 on Global unexplained. Unknown fields are unnamed, not lost.

## Session 2026-11-02 (third round)
1 Actor lighting committed: per-vertex, per-sector. Intro RMSE against the original improved at all shots (actor region 0.133 to 0.123, 0.131 to 0.116). Gate passed 161s. Gogoud's face still 0.55 of original: omni overhead gives a level face little; extra original light not found.
2 Fixed cameras exist: iDummy_CameraFixe, iDummy2 (model 397), no stand-ins; fixed_camera.json proves one doorway in, 0.5s cut, follow back. Look button only aims (Global dsg_17 = Hype dsg_51 && dsg_52). Comparison waits for the recording.
3 Still pair t20, t50: fitted scale 1.002, shift 0, walls and ground within 1 to 3 percent, sky red 0.88, port about 10 to 14 percent softer (gradient p90). 62 to 69 percent of squared error is in 4 percent of pixels: actor poses and cloud drift, not render.
4 dsg_17 on Global = crossbow aim flag (Hype dsg_51 && dsg_52; 52 follows Button_GetCrossbow), read by 437. Mannequin spin: 939 normal 1, 12 clips, parts rotate up to 178 degrees. Death statue plays in the port; matches original through actions 316, 343, statue itself port only.
5 Sound not fixed: table is linear, /127 right; bed matches none of 605 sounds or 39 APM streams at any rate; voices are gain only, 1.9 of 4.6 dB is distance. Suspect held microphone pose.
6 Brigand: converts beside manoir (3.6 min), one shared conflict of 4573 (pickup_category moved to the level inventory). Dialogue import no longer gated on level name. to_brigand.json walks save to tunnel, loading screen, arrival dialogue, control, walk, F5; brigand_load.json reloads. Gate route now ends in brigand. Travel save is a stand-in without world records.
Rendering direction: lights and sectors are typed SourceLight/SourceSector nodes, no JSON blobs; parity shader switchable (astrolabe/rendering/parity_lighting, ASTROLABE_LIGHTING=native). Shadows per actor from 3dData +0x198, blob stand-in for every kind. Stills paired by action and frame (still_pairs.py, Perso3dData+0x78 low 16 bits): camera exact, close-ups 0.87-0.96 colour, red lowest; face mouth differs.
7 VectorNorm, VectorNormalize, IsValidWaypoint, CollideWithWall real. Manoir 101 stand-in sites, Brigand 518. Gate passed 171s. Known failing: save_load_selection fixture uses ORIGINAL_IMPORT removed by 463be33.

## Session 2026-11-02 (fourth round)
1 Sound: fresh capture by tapping Orrery's private sink (session vg/capture.py); Oct 3 take's voices don't match the game, so earlier waveform exclusions were void. Dialogue is L=R in the original; speech unpanned, sqrt2 for Godot's constant-power centre. Lines -2.1, +1.1, +4.7 dB. Bed -41 vs -51, wide, unidentified: only music matches on 369 sounds and 39 APM.
2 Face: not found. Ruled out statically: +0x34 lists, neighbour lists, SO light, RLI, received intensity, painting, light cap; source omni formula added, no visible change. Needs a live read of the light list.
3 Brigand: SetActionReturn before a meta action compiled away; SetHitPoints, Fight_RemoveAndReadHitPointsEnemy, DistanceCaracToWP, CloserWP, SeePosition/PersoWithOffset, CollideWithPerso. Manoir 96 sites, Brigand 383 at the last count. Travel saves keep per-actor world records; brigand_load 0 script errors, no dialogue box in the shot, control not exercised by the route. Loading screen left alone: source has no in-frame artwork.
4 Save unknowns 573 to 248. Sector sound events (music on sector entry, 004480e0) decoded and exported, runtime hook in; regenerated level.tscn shows none, unverified. Test targets fixed for the shadow field. Gate passed 116s, after one original failure overlapping an Orrery rebuild and one F5 unsettled refusal.
Scale: fine grid median 1.0015 (old 0.004 grid never tried 1.000). Parked: port stayed 1024x768 (test hardcodes root.size), so the 640 and 800 fits don't answer it.
Recording prepared in ~/Projects/recording, not launched. Recorder fix (window change opens a new segment) compiled, not run live.

## Session 2026-11-02 (take analysis)
1 Recorder: actor reads no longer stop the game. Dropouts 419 flagged 10 ms windows a minute to 0; read 44 ms to 0.39 ms median, 97 samples, 0 gaps.
UnderSampled's bugs: billboards lost by the parity shader variant, fixed; Hype's voice silenced by distance to held Micro, speech now non-positional, gain fitted; HUD frames and armor added; magic ring not done. Soak 6.5 min 60 FPS, RSS flat: low FPS not a time-based decay.
Face 0.55: it is a sprite; 00491f70 sprite branch has no cosine. Applied, not re-measured.
Corner: contact normal nz 0.515 to 0.58 on an edge, above Hype's slope_limit 0.5; port's 45 degree floor is nz 0.707.
2 Replay: intro gap 0.0 to 147 s; splits at control return. Resync run valid to 464 s only: port left for Brigand about 5 s early, then stayed there. Census: 3 to 5 of 71 actors change in 4 s. Fixed cameras, load/save and return not compared.
3 Corner: one-line floor_max_angle from slope_limit, drops rest at 7.79 to 7.91, gate passed 176s. Running jump untested. Side effect: all slopes to 60 degrees are walkable floor.
HUD confirmed after sword draw: frames, shield, sword bar; ring and bolts missing in that shot.

## Session 2026-11-03 (frame rate)
Barrel slowdown: killed barrels were refused (activation not converted), their fade looped forever rebuilding transparent materials each tick, and each fade/blink compiled a new shader. Before: 3 FPS sustained after the hits (2.4 s of barrel AI per second). After: 210 to 280 FPS. Kill now deactivates (stand-in for the component reset); blended shaders cached. Remaining: about 0.9 s one-time hitch at the first hit inside Hype's AI, cause not pinned. Brigand smoke slowdown not measured. Recorder freezes the game at stop (built, not run live). Gate passed 190 s.
Brigand start: one 2 FPS sample (about 0.5 s) after load, not in actor AI; then 80 to 100 FPS, enemy AI the main cost (wolves 180 ms per 2 s). Not smoke particles. Hit hitch cause: first load of generated object templates, 290 to 380 ms each, on the main thread; threaded prefetch for all actors made it worse (1.5 s, lower FPS), reverted.
Control return: heading and camera match at handoff; a dialogue-skip Space from the original's longer opening landed in the port's gameplay. Replay drops such keys; now matches to about 171 s, then drifts after a 0.7 s late input from the hit hitch.
Brigand checklist started (docs/astrolabe/brigand-checklist.md).
Hit hitch: material diffuse change walked the whole level 3 times (0.8 s); index fixed, Hype AI at hit 0.99 s to 0.1 s, worst frame 14 to 240 FPS. Templates kept loaded (weak cache re-parsed them per generation). Character/behavior preload cycle removed (intermittent threaded-load failures).
Load: Hype animation library 407k tracks to 129k (per-channel active part), 1.85 to 0.6 s each. Manoir Load Game 17.2 to 12.1 s, Brigand arrival 14.6 to 10.4 s; original about 1 s. Remaining: AI script compile 1.7 to 2.1 s, texture .tres 1.1 s, level.tscn text 0.3 to 0.6 s. Binary .scn conversion of the whole tree measured 7.5 s vs 13.3 cold before the track change.
Byte coverage committed: Manoir 73.7% interpreted, 25.8% untouched; Brigand 78.7%, 20.8%.
Replay: no late inputs now. Next divergence 163.6 to 164.1 s: original plays turn actions 200/201 (yaw +32), port goes to run 92 (+14 to 22); paths 6 units apart by 172, original's stairs walk n49 triggers at y 141, port misses it. Port behavior difference, not harness.
Correction: 200/201 are Hype's sword draw (dsg_162), not turns, and the port plays them. Original turn rate measured at 158 deg/s standing, walking and running (data 160). Stairs miss is heading drift over 171 to 173 s under 0.5 s sampling; resync replay next.
Textures: 903 source mip chains were ImageTexture .tres with embedded images (86.7 MB, since eab0f77); base PNGs were already imported. Now .mips.dds, loaded natively with exact levels (49a39c2). Export preset added; export templates not installed, measured with --export-pack plus the system binary. Load Game/Brigand: pack 5.9/6.9 s before, 6.1/6.7 after; project 12.6/12.7 before, 8.2/9.9 after. Gate passed 150s.
UnderSampled's pickup freeze: Hype normal 36 returned at a SetActionReturn policy 0 stand-in; decomp shows policy 0 means continue. Compiled as sequence (b9132f2), 37 sites. Comparison running.
Resync replay (pose snap every 3 s): port follows the stairs walk (177 s n49 matches), training and Gogoud to 329 s. Behavior gaps: 222 to 237 s port held in n28 while the original is free (n21 jump); 267 to 277 s original plays n78/n90 (actions 370, 362) and the port stays n4; after 340 s port Hype stays at (-2.1, 152.6) in n4 a28 and ignores input for the rest of the take. Not yet diagnosed.
UnderSampled's bugs: (1) flasks and barrels start at the file position in both engines and never move in the original (Orrery); the port's barrel Fire run produced no drop, so the floating potion is not reproduced. (2) Crossbow: natural training from the original save creates bolts that hit the mannequin in the port; not reproduced. (3) Pickup: SetActionReturn fix removes the normal 36 lock; the item camera (iCamera_HypePrendObjet, models 703 and 868) still hits the SetCameraPosition stand-in. Bridge flask is not collectable from the save in either engine.

## Session 2026-11-03 (UnderSampled's bugs, export profile)
Floating potion: the barrels drop nothing in either engine (designer value 4 is 0 in the original, Orrery) and UnderSampled's video shows staves only. The orb that floats is Gogoud's magic orb (iIcons_Manoir); it floats in the original too (route take 263 s). Forced drop found a real bug: generated items had no contact and fell through the floor; point-contact stand-in (f93e2e3), drop now rests.
Crossbow: in the linear take the original selects the crossbow with 10 bolts. Replays of both takes diverge in Gogoud's training sequence, not ammo: route take h7, the port gives the crossbow 24 s early and later counts the crossbow hit as the wrong mannequin (Gogoud normal 6, mauvais_mannequin). Linear-take replay ended inputs at 143 s (UNTIL too short); not conclusive. Open.
Pickup cutscene: the original's is n33 -> n78 -> n90 (14 s, "master of Focus Magicum: Javelin"), driven by iIcons_Manoir (868) and its camera iCamera_HypePrendObjet, already compiled with real camera calls. Not reached in the port: the orb only appears after the crossbow stage, which diverges. Save0 is post-training, so routes from it cannot test this.
Export profile (pack, Manoir Load Game): cold 5.8 to 6.2 s = 3.8 to 4.0 level load (closure: PackedScene 4.5 s single-thread incl. level.tscn 1.9, Hype 1.5; GDScript compile 2.3 even tokenized; Hype animation libraries 0.7 s each, two copies), instantiate 0.12, tree 0.19, first frames 1.5 to 1.7 (shader compile). Warm shader cache: 4.15 to 4.2 s, Brigand 6.2 to 6.3.
Inventory/menu checklist written from UI-scope byte coverage.
Training divergence: not a Gogoud bug. Port training from New Game (closed loop, training_orb.json) follows the original's order through sword, bolts, crossbow, mannequin03, orb walk and the Focus Magicum cutscene (33/78/90, 362 at +6.5 s and 90 at +8.5 s in both). UnderSampled's crossbow bug: Gogoud's crossbow stage has i_Event_Fleches drop bolts when Hype has none; the drop fell through the floor before f93e2e3, so Hype dry-fired. The 222/267 s replay splits were open-loop sword aim (hits landed on the body, not the arms). Correction: "Gogoud hands the crossbow over 24 s early" was a misread.
Replay with the fix (h8, resync 3 s): matches to 412 s including orb and Fire; the 340 s stall is gone. Next divergence 360 to 370 s: port Hype falls off the bridge (n92) where the original runs across; resync recovers by 380.
Root rotation: source applies per-frame motion rotation (004436c0/00435db0), the port ignores it. The standing sword swing has none (original measured 0 deg), so not a factor here; not implemented.
Unequip from 0041d010 (a116696); letterbox dialogue x fixed (d9a23dc). Gate passed 154 s.
Round (bridge, segments, boxes, rotation, inventory): bridge fall is downstream of the replay's magic stage not completing (sword stays drawn, run 92 not 33); closed-loop magic stage passes. Found and fixed: card-less generated objects fell under gravity (Fire effect sank 1.1, d13f6a7). Segment replay mode from take save snapshots (cbdaed9); 448 s snapshot replays to the end of the take through both Brigand entries once source pause/options keys are skipped (8d04e94). Remaining segment divergences: 539-601 s port held in scripted walk n49; 682-702 s port replays the statue sequence (n16/67/70). One of three runs held the Brigand exit lock without a transition (intermittent). Boxes: text anchor fix for all boxes (fdd7a5d). Frame rotation implemented, gated by AI turns (aa4d811). Menu item use (c0fb894). Gate passed 149 s before commits.
Round (statue, walk, exit lock, cameras, Brigand): items 1-3 were replay harness artifacts, not port bugs. Statue at 605 s: the Esc opening the source pause menu lands 0.3 s before phase 16, so the port's pause menu opened and a later Space started New Game. Stairs walk and exit lock: the 3 s resync teleported Hype mid-script and across levels. Fixed in the harness (934f63e); natural exit-and-return runs 4 of 4 clean, no race found in the game. 448 s segment now matches through the statue and lectern. Recorder samples now carry the active camera (0b1bce6), verified on a live recording (16 of 16 samples). Fixed cameras for this take: one tunnel shot matches by eye; no camera data to compare more. Enemy health bars implemented from 0040c4a0/0040c8a0 (30c7e00): boar A 3 hits, fill 77/51/25/0, bar gone after 5 s. Gate passed 93 s (first run after regen failed to preload three Brigand sound events; rerun passed).

## 2026-11-03 combat, HUD, preload wobble

- Enemy damage: Cond24..27 (zone-type collision, 0042f980) ported (af8a532). It was a stand-in reading 0 in boar, guard, thief and bat AIs (9 sites). Boar A now hits Hype 1 to 3 per hit (50 to 37 in 16 s, normal 15, blue flash); the take's sword bar shows 1 to 3 per boar/thief hit. Exact per-hit damage not comparable (no life in samples, enemies not sampled).
- Wolves, bats, thief: Hype's swings don't register in the port (no bars). Wolf model 1203 has 12 untyped stand-ins plus Cond30, 4-432, 4-53. Bat flies out of reach. Thief starts its camera first. Beehives not run (crossbow aim). Open.
- HUD (12a9b51): enemy-meter frame (Fix panel 1) shown while any row is active; bars match the take within 2 px; both meter timeouts read from the exe (5000 ms). Bolt count at the source anchor plus a measured stand-in offset for FON's 3D projection, within 1 px.
- Magic ring: analysed, not implemented. Spell slots (0043a450) plus the MP arc, a 9-vertex fan object (0043a6a0/00439e50). Details in manoir-checklist.md.
- Preload wobble: not import-cache ordering and not regeneration-related. Fresh regeneration then gate passed. Gate route alone failed 1 of 6 (Manoir Gogoud sound events, during a concurrent Godot run); direct route bot 12 of 12. It is a rare threaded script-preload parse failure. Initial loads now retry as transitions already did (b74d1dd), but a failure that still yields a loaded scene leaves that script broken, so the gate stays strict. Regenerating a shared change needs Brigand's selection dropped from the manifest first: prepare-game and port each refuse to change a file another level owns.
- Floating flask (UnderSampled's correction): iFioleBleue_NearBrigand matches the original live within 2 px. iFiole_Pont floats 0.78 in the port, consistent with its data; no original view yet (needs an original New Game to the bridge).
- Not started: camera Type3 multi-contact slide.

## 2026-11-03 round 2 (load stall, policies, wolves)

- Threaded load "parse errors" were the fallout of a real stall: in Godot 4.7, script compiles inside a threaded level load spawn their preloads on other pool threads while GDScriptCache holds its mutex, and two can wait on each other (progress frozen near 0.5). Fix: compile the level's and shared generated scripts on a plain Thread first (48680b0, eb06bc4). Under one busy loop per core: 3 of 3 stalled before, 0 of 18 after; unloaded 0 of 30 after; Brigand load median 11.0 s to 12.6 s. Gate stays strict and passes.
- Regeneration snag fixed: shared-file changes mark other owners stale in the manifest, gate refuses stale content (5ddbc6f).
- Policies: P=1 before a procedure compiled as a rule hold; 4-432 Fight_SubHitPointsEnemy; variable actors (20e928d). Brigand stand-in sites 344 to 225.
- Wolves: designer actor values stored as SuperObjects now resolve (1283d81); wolf takes 5 per sword hit and no longer sticks in normal 6.
- Not done this round: thief/bat/guard verification (harness `near` causes falls), armor meter, inventory meters, magic ring, bridge flask live check, camera slide.

## 2026-11-03 checkpoint (route bot, Manoir span)

Commits: ee62a41 magic-chain note; eb57d89 static-first / no-unsourced rules (AGENTS.md, testing.md); 5068b03 adaptations sweep + addendum; 9df5cdd New Game _process fix (crossbow target was never set after the opening; bolts aimed at world origin); 06466d9 route bot follow work. Gate not run for 9df5cdd (no new runs at checkpoint).
Reverted: Fire hold comment (unsourced); bot arrow-release and spot-wait (regressed the sword stage in ts2, ts3).
Bot: training passed through Normal18/19 and key (dsg_97=21) in tf3 and tf4; failed in ts1 (Enter lost with an arrow held), ts2/ts3 (sword swings 0.6-0.9 m off the spot). Gate never opened in any run with the key; exit transition not reached. Snapshot shortcut: take has none between 240 and 314 s.

## 2026-11-03 round 3
Commits: 3398263 strict stand-in mode (default off; strict gate stops at hud-count-offset in _ready, then load-placement, then squirrel 816 generic-untyped within the first second); e0bfdb7 self behavior change (291 guard sites removed; 3 true self sites, model 1290; not Gogoud/Hype, so not the dialogue/training cause); route bot (dropped cast fixed, motion tweaks). Gate passed 154 s after regen.
Bot runs tr1-tr3: all casts fire; training still flaky (tr1/tr2 one arm only; tr3 sword stage stalled at Gogoud N4 stage 1); exit not reached. Geometry: from the take's own spots, cast 1 hits the body and casts 2-3 hit arms; the margins are ~5-10 cm. Spot-approach attempt backed out (still-window counted the cast lunge).

## 2026-11-04 overnight checkpoint (converter, typing, stand-in ports)
All 37 levels convert (main 1d79bcf). Converter fixes: zero-count geometry arrays, empty surfaces, all DNM card kinds, theme natural part order (004fa5c0), waypoint-array stores, non-finite justification, shared-family actions; stand-ins zone-past-slots, real-into-vector, unrelocated-way-list (casino word 0x12345678). Ported from recovered bodies: Action_GoToWP, Proc_Turn2, Ultra TurnPerso, GetNormalCollideVector/GroundVector, ReduceIndexOfVectorArray, Cond_CollideMovingZDM (Manoir+Brigand stand-in sites 774 -> 640). hype-decomp rewrites: 0054b110, 00523b50, 00542bb0, 004260f0, 0043e340/370, 0053b990, 0053ba40, 00533c90. Gate passed 155 s. Not done: untyped scripts (camera actor operand, type-13 behavior designer variables, Ultra receivers), camera/map/target procs, items 4-7.

## 2026-11-04 late checkpoint
Usage (stage CLI, anthropic, kip-zephyr): 11:30:42Z session 2% (the 11:26Z "100%" read was a rollover artifact), 11:43:15Z session 9% / week 74%. Live Orrery checks (b8f3ae3): field 7 confirmed dynamically (prev = outgoing behavior); type-13 field types confirmed live, pointer values still null (assigning behavior not run). Commits: 828d6bb, ddb2b28, e655c98 (single-binary regeneration of all 37, results3 manifest), 1de71a5 inventory, b8f3ae3, b7dab1b (Ultra ChangeAction), diagnostics. Open: actor-field (operator 2-25 receiver, kind-39 field), camera target actor, Ultra-unsupported receivers, directional turns (dynamics events 1-4 via 0052eeb0; needs dynamics porting).
