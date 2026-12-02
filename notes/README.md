# Working notes and records

`notes/` holds information that changes as work proceeds: dated observations, implementation status, experiments, plans, reviews, handoffs, and historical designs. Use `docs/` for durable explanations of OpenSpace knowledge and Astrolabe, Rete, and Orrery design.

[`historical/`](historical/) preserves material from superseded or archived approaches. Historical instructions and completion claims do not define current Rust requirements.

## Common records

The [review and working sessions 2026-11-01 to 04](review-and-sessions-2026-11-01.md)
records the 2026-11-01 regression review, the Cond123 dead-player root cause,
milestone 2/3 progress, frame-rate and load causes, take/replay divergences
and UnderSampled's reported bugs, as a dated log.

The [audio request scope and completion handoff](audio-channel-semantics-2026-10-09.md)
records source module isolation, deferred speech completion, entrance-gate loop
cue evidence, untranslated mixer contracts and prepared Luna validation.

The [New Game entrance gate correction](new-game-gate-vector-minus-2026-10-09.md)
and [dialogue continuation handoff](dialogue-continuation-2026-10-09.md) trace
source vector subtraction, the native continuation button, input ownership and
the still-unobserved Hype speaking stall. The
[action completion follow-up](action-completion-targets-2026-10-09.md) preserves
completion target identity and Cond123's evaluated actor operand.

The [source fade and preference handoff](audio-mixer-separation-2026-10-09.md)
records the independent native mixer controls, exact DWORD-to-byte gain,
static/dynamic publication, dedicated clean-source evidence and PCM test plan.

The [software attenuation handoff](audio-software-attenuation-2026-10-09.md)
records the checked plain-wave driver applicability, source pseudo norm,
single-Micro publication, remaining gain/selector limits and prepared PCM check.

The [save selection and startup restoration](save-startup-restoration-2026-10-09.md)
records the partial native-slot precedence defect, source gold ownership,
all-Brain restoration ordering, exact supplied state and pending runtime checks.

The [gameplay performance composition](gameplay-performance-composition-2026-10-09.md)
records the combined dormant-bank and indexed camera fixes, interface84,
static integration repair and scoped actual-game publication receipt.

The [camera sector lookup static handoff](camera-sector-index-static-2026-10-09.md)
records exported native bindings, BVH queries, publication-result reuse,
integration/regeneration requirements and unmeasured behavior/performance.

The [Manor ambient/channel composition](manor-ambient-channel-composition-2026-10-09.md)
records both integrated corrections, synchronized Rete62/support83 source,
camera-sector lifecycle publication, remaining source fidelity boundaries and
the completed Manor-only publication and normal game launch handoff.

The [Manor channel visibility static correction](manor-channel-visibility-static-2026-10-09.md)
traces the two absent-channel initialization failures, original request/default
semantics and the actor-owned native correction without a new acceptance run.

The [Manor promotion and actual-game acceptance](manor-promotion-acceptance-2026-10-09.md)
records the approved main promotion, complete four-scope native publication,
the single failed New Game session and its traced mana-subtraction guard.

The [isolated Manor static integration](manor-static-integration-2026-10-08.md)
records exact training/tunnel/presentation provenance, conflict reconciliation,
the unpublished schema/interface union and lifecycle findings without tests,
exports or changes to the accepted main Godot project.

The [Manor courtyard static audit](manor-courtyard-static-audit-2026-10-08.md)
records the finite source wall, adjacent passage, material/sector eligibility,
saved gate branch and missing user-contact observation without runtime acceptance.

The [Manor death and fall static implementation](death-fall-source-2026-10-08.md)
records the source cliff/bridge and zero-life producers, connected byte damage/
placement APIs, native terminal policy, unchanged checkpoint admission, and
remaining camera/presentation/reset dependencies.

The [static Manor key/gate implementation](gogoud-key-gate-static-2026-10-08.md)
records the source Gogoud key producer, Object selection, attachment and lift
contracts, save ownership and remaining training/presentation dependencies.
It carries no runtime acceptance claim.

The [integration disposition](integration-disposition-2026-10-08.md) audits all
preserved worker branches/worktrees, records merged/superseded/active work, and
reconciles missing evidence. The [save/AI research catalogue](save-ai-gap-catalogue-2026-10-08.md)
retains source traces with a current integration-status override, rather than
replaying its old worker queue.

The [actor Brain save helper disposition](actor-brain-save-helper-disposition-2026-10-08.md)
accounts for `f21a7fc`, its existing production-slot equivalents and replacement
fresh-process/atomicity regression without adding unsupported saved fields.

The [save fork capability audit](save-fork-capability-audit-2026-10-08.md)
compares `294bd26` by actual behavior, identifies lost component persistence and
JSON guards, and records schema ownership plus the independent live-Boolean fix.

The [Manor pickup/barrel integration](manor-pickup-barrel-integration-2026-10-08.md)
records source dispatch, native actor bindings, actual game HUD/save ownership,
bounded verification and the exact isolated-branch merge sequence.

The [native checkpoint restoration](native-checkpoint-restoration-2026-10-08.md)
implements component-owned life/armor saves, semantic player resolution,
bounded checkpoint admission and JSON-compatible scalar guards, with explicit
schema/shared-file integration boundaries and native behavior evidence.


The [Manor intro integration wrap-up](intro-integration-wrapup-2026-10-08.md)
records the rebuilt actual root game, bounded startup results, critical armor
and camera blockers, parked peer commits and the proposed next steps.

The [fork-first integration ledger](fork-first-integration-2026-10-08.md)
records the source fork, checkpoint merge, accepted queue, reconciliations,
explicitly held work, and validation evidence.

The [armor catalog and AI port checkpoint](armor-ai-port-2026-10-07.md)
records the isolated Fix-owned armor implementation, its source boundaries,
and focused validation limits.

The [in-engine manor opening checkpoint](cinematic-opening-source-2026-10-03.md)
records typed/shared route conversion, the original opening actor/camera capture,
the validated native Gogoud component, explicitly deferred wind and remaining
startup blockers.

The [intro camera source-first checkpoint](intro-camera-source-first-2026-10-07.md)
records exact MainActor binding, viewport registration, target reset, mapped
mode-zero inputs, and the still-unsupported controller smoothing and sector
history.

The [Crossbow fixes and evidence](crossbow-fixes-2026-10-02.md) continue the
October 1 handoff with fixture recovery, typed original contact identity,
native reaction-zone contact and spent-ammunition reload checks.
The [free-flight followup](crossbow-free-flight-2026-10-02.md) adds native
counter-expiry/aiming regressions and records the original missed-shot and
enemy-damage fixture gaps.

The [current roadmap](remaining-work.md#current-roadmap--2026-09-27) groups ongoing
and upcoming work: recording/replay, loading efficiency, manor gameplay parity,
graphics, savegames, UI and Rete coverage. Its dated scope takes precedence over
older priority statements in the historical checkpoints below.

Ready-to-use Sol implementation handoffs: [Godot loading efficiency](loading-efficiency-handoff-20260927.md),
[Orrery recording/replay with the external BDD suite](orrery-bdd-handoff-20260927.md),
and [save-game investigation and first persistence slice](savegame-investigation-handoff-20260927.md).
The follow-on [comprehensive save-game semantic mapping plan](savegame-semantic-map-handoff-20260928.md)
targets record meanings and corpus coverage beyond that first slice.
It also permits bounded improvements from those findings across Godot, its AI
API, Astrolabe and Orrery while keeping mapping primary; essential authored
research belongs in linked notes rather than only in ignored generated output.
Its [current mapping checkpoint](savegame-semantic-map-progress-20260928.md)
reconciles record occurrences, source allocation/actor joins and unknown families.
The [pause checkpoint](savegame-pause-checkpoint-20260928.md) records the stopped
state; the [revised estimate](savegame-estimate-update-20260928.md) replaces the
initial timing assumptions using observed semantic progress and remaining gaps.
The [durable save evidence ledger](savegame-semantic-evidence-20260928.md)
records verified meanings, source anchors, negative results and local evidence hashes.
They are independent assignments, not a prescribed order for the roadmap.
The [dated save results](savegame-results-2026-09-27.md) record the structure
catalogue, source mana reload proof and native Godot persistence scope.
The [dated Godot loading results](godot-loading-efficiency-2026-09-27.md)
record before/after menu, rendered-frame, import and original-game timings.
The [FFV1 and Ut Video evaluation](video-codec-evaluation-2026-09-27.md)
benchmarks both codecs on a retained Orrery capture.
The [Orrery private audio record](orrery-audio-recording-2026-09-27.md)
documents the short full-session proof, routing isolation, and timing limits.

Start with the [[notes/implementation-progress|implementation report]] for current demonstrated coverage. Open work is tracked in the [[notes/godot-gameplay-plan|Godot gameplay plan]] and [[notes/realtime-comparison-plan|live comparison plan]]. The [[notes/orrery-live-session-2026-09-23|live Orrery session]], [[notes/behavior-suite-2026-09-23|movement BDD checkpoint]], [[notes/godot-movement-bdd-2026-09-23|Godot movement continuation]], [[notes/camera-research-2026-09-24|deferred camera research]], and [[notes/environment-fog-evidence|fog evidence]] preserve dated observations; [[notes/testing-history|testing checkpoints]] retain earlier suite results. Topic-specific [[notes/texture-validation-2026-09-12|texture timings]], [[notes/material-transparency-evidence|pixel comparisons]], and [[notes/scene-hierarchy-checkpoint|scene hierarchy status]] preserve detailed evidence that changes over time. Material inherited from retired approaches is indexed under [`historical/`](historical/), including the [historical-note index](historical/README.md).

The [[notes/intro-initialization-2026-10-07|intro initialization checkpoint]] records the source-backed Hype armor selection implementation and the distinct camera/statue blockers still open.

The [loading-presentation checkpoint](loading-presentation-2026-10-07.md)
records the decompiled window-caption stages, the observed threaded-resource
progress contract, and native Control ownership; the
[loading-vignette research](research/loading-vignette-2026-11-04.md) replaces its
missing-art conclusion with the per-level `pgb.bin` vignette and bar.
The [AI audio fade trace](ai-audio-fade-static-trace-2026-10-08.md) records the
source-reached voice/effects procedures, matching executable ranges, and the
Godot channel and lifetime mapping.
The [Manor training static implementation](manor-training-static-2026-10-08.md)
records mannequin action sequences, progression dependencies, native pursuit,
activation and camera reset, and the remaining runtime verification limits.
Start with the [[notes/implementation-progress|implementation report]] for current demonstrated coverage. Open work is tracked in the [[notes/godot-gameplay-plan|Godot gameplay plan]] and [[notes/realtime-comparison-plan|live comparison plan]]. The [[notes/orrery-live-session-2026-09-23|live Orrery session]], [[notes/behavior-suite-2026-09-23|movement BDD checkpoint]], [[notes/godot-movement-bdd-2026-09-23|Godot movement continuation]], [[notes/camera-research-2026-09-24|deferred camera research]], and [[notes/environment-fog-evidence|fog evidence]] preserve dated observations; the [hidden-cheat investigation](hype-cheat-exploration-2026-09-12.md) and [cheat-save experiment](cheat-save-experiment-2026-09-24.md) record source-game tests. [[notes/testing-history|Testing checkpoints]] retain earlier suite results. Topic-specific [[notes/texture-validation-2026-09-12|texture timings]], [[notes/material-transparency-evidence|pixel comparisons]], and [[notes/scene-hierarchy-checkpoint|scene hierarchy status]] preserve detailed evidence that changes over time. Material inherited from retired approaches is indexed under [`historical/`](historical/), including the [historical-note index](historical/README.md).

## Local evidence index

These git-ignored local artifacts support specific notes. They were gathered on
2026-11-13 from retired development worktrees, clones and scratch
directories, and organized under the canonical checkout. Each is listed with the
feature it supports, the citing record and its origin. The full per-file sha256
manifest is `output/retired-development/MANIFEST.sha256`. Retirement details
are in [development-copy retirement](research/zephyrus-devcopy-retirement-2026-11-13.md).

| Feature | Evidence (local, ignored) | Cited by | Origin |
|---|---|---|---|
| Intro camera 437 | `output/retired-development/fork-first-integration-20261008/_kept-from-pruned/output/fork-first-newgame-camera-20261008/newgame-camera-20261008/project/generated/hype/levels/manoir/ai/models/fix/437.gd` | [camera437 source audit](camera437-source-audit-2026-10-08.md) | worktree, branch `codex/fork-first-integration-20261008` |
| Fork-first New Game camera | `output/retired-development/fork-first-integration-20261008/output/fork-first-newgame-camera-20261008/` (`final-interface65-raw343-20261008/evidence/intro-attempt-8/` and siblings) | [fork-first integration](fork-first-integration-2026-10-08.md) | same worktree |
| Intro armor camera bindings | `output/retired-development/intro-armor-camera437-20261008/` | [intro armor camera bindings](intro-armor-camera-bindings-2026-10-08.md) | worktree, branch `codex/intro-armor-camera437-20261008` |
| Location title | `output/retired-development/location-title-20261008/output/location-title-evidence/` | [location title audit](location-title-audit-2026-10-08.md) | worktree, branch `codex/location-title-20261008` |
| Manor courtyard and tunnel | `output/retired-development/manor-courtyard-collision-20261008/output/courtyard-trace-20261008/` (`source-rete/`) | [courtyard audit](manor-courtyard-static-audit-2026-10-08.md), [tunnel](manor-tunnel-static-2026-10-08.md) | worktree, branch `codex/manor-courtyard-collision-20261008` |
| Intro music | `output/retired-development/clone-intro-music-source-20261008/output/music-evidence/` | [intro music source](intro-music-source-2026-10-08.md) | clone; refs under `refs/keep/astrolabe-retired-20261113/clone-intro-music-source-20261008/` |
| Manor pickup/barrel | `output/retired-development/clone-manor-pickup-barrel-20261008/output/evidence/` | [intro integration wrap-up](intro-integration-wrapup-2026-10-08.md) | clone; refs and stash under `refs/keep/astrolabe-retired-20261113/clone-manor-pickup-barrel-20261008/` |
| Main menu QA | `output/retired-development/codex-task-4-astrolabe-menu/output/menu-qa-2133a89-r1/run/` | [main menu](main-menu-2026-10-03.md) | Codex worktree, branch `ui/main-menu-fidelity` |
| Inventory and pause QA | `output/retired-development/codex-task-4-astrolabe-inventory/output/inventory-qa-aa14a8e-r1/run/results.json`, `output/retired-development/codex-task-4-astrolabe-pause/output/pause-qa-2047ea0-r1/run/results.json` | [cinematic opening source](cinematic-opening-source-2026-10-03.md) | Codex worktrees, branches `ui/inventory`, `ui/pause-menu` |
| UI font reload | `output/retired-development/codex-2026-10-03-task-2-workspace/ui-font-reload-20261003-r9/report.json` | [New Game turn](new-game-turn-2026-10-03.md) | Codex task-2 workspace (`ui/font-cache-load-order`) |
| Live checks (prevcomport, DSG13) | `output/retired-development/siblings/astrolabe-review-20261101/orig/local/` (run configuration and `orrery-runs/`; its prefix copy was disposable and removed, with saves kept under `_kept-from-pruned/`) | [live checks](research/live-checks-prevcomport-dsg13.md) | review scratch directory |
| Route bot (paused) | `output/retired-development/siblings/astrolabe-session-20261102/bot/` | [route-bot state](research/route-bot-state.md) | session scratch directory; inactive |
| Session takes, replays and analyses | `output/retired-development/siblings/astrolabe-session-20261102/` | [review and sessions](review-and-sessions-2026-11-01.md) | session scratch directory |
| Original-engine save slots | `reference/save-fixtures/` | [reference README](../reference/README.md#additional-local-save-fixtures) | see the reference README |
