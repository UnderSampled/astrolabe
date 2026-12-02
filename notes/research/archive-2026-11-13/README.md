# Archive: Zephyrus cleanup 2026-11-13

**ARCHIVAL ONLY.** These patches are *not* applied to `main`. They are not
active gameplay, runtime or route-bot code. They are kept so that work found
during the [cleanup](../zephyrus-cleanup-push-prep-2026-11-13.md) survives a
GitHub-only migration. Both are plain-text source and doc diffs. Checks run on
both: no binary hunks, no non-ASCII bytes, no credentials, no game data.

| File | Bytes | sha256 | Source |
|---|---|---|---|
| `b56a354-armor-ai-feature-port.patch` | 140446 | `22495ff687d3d9a2165ee4ce2d55812f428a181fb92c4d5cb38806ae9e1c7075` | `git format-patch -1 b56a354d9760fa329f7318dc9370bf37c79e97dc` (byte-identical to a fresh run) |
| `worker-route-bot-wip.patch` | 6818 | `aafaf4a39978d68a24187074136e360c056663bb3a68afddf9924e75232bfc68` | exact copy of `output/demo-closeout-20261105/tracked/worker-route-bot-wip.patch` (the original is kept) |

## Applying (only on purpose)

- Route-bot `--aim` hand-off WIP (`godot/tests/route_bot.gd`,
  `tools/take_route.py`). Bot work is paused pending redesign; see
  [route-bot-state](../route-bot-state.md). It applies cleanly to `2c61d85`:
  `git apply --check notes/research/archive-2026-11-13/worker-route-bot-wip.patch`,
  then `git apply` the same file.
- "Port Fix armor catalog and AI operations" (2026-10-07, 47 files). Its parent
  is `1d2b975da45850571623f71ff119fb86e95a5b47`, and it **does not** apply to
  the current `main` (`tools/test-manifest.json` conflicts). To review it:
  `git switch --detach 1d2b975da45850571623f71ff119fb86e95a5b47 && git am notes/research/archive-2026-11-13/b56a354-armor-ai-feature-port.patch`,
  or on Zephyrus `git show refs/keep/astrolabe-cleanup-20261113/b56a354d9760fa329f7318dc9370bf37c79e97dc`.
  No local branch holds it as a patch, and `git cherry` against `main`,
  `integration/static-armor-ai`, `codex/save-ai-catalogue` and
  `codex/intro-armor-camera437-20261008` finds no equivalent.

## Local recovery refs (Zephyrus only, not pushed)

These are the detached HEADs of three `/tmp` worktrees that
`git worktree prune` removed. The refs keep the commits from `git gc`.

| Ref | Commit | Status |
|---|---|---|
| `refs/keep/astrolabe-cleanup-20261113/b56a354d9760fa329f7318dc9370bf37c79e97dc` | 2026-10-07 Port Fix armor catalog and AI operations | unique (patch above) |
| `refs/keep/astrolabe-cleanup-20261113/b9c351f8f29051cfaa653f742232e71950cc50c3` | 2026-10-08 Preserve absent logical-channel visibility requests | patch-equivalent in `main` |
| `refs/keep/astrolabe-cleanup-20261113/458871fcb4ef2f0f9d38093f5efc2c4a27abbe00` | 2026-10-08 Record connected source query recovery in courtyard audit (4 commits) | patch-equivalent in `main` |

## Local branches with commits not in `main` (58)

All of these stay as local refs on Zephyrus. None is on origin (origin has only
`main` and `gltf`), so they will not reach Sandbox through GitHub.
"Ahead" is `git rev-list --count main..<branch>`.

| Branch | Ahead | Tip | Subject |
|---|---|---|---|
| `camera/follow-runtime-20261009` | 2 | `cf6f691` | Present the registered source camera at game startup |
| `camera/native-semantics-20261008` | 5 | `52e9278` | Implement source-informed native point and waypoint travel |
| `codex/actor-world-save-restoration` | 4 | `f7d6416` | Add optional Brain save projection |
| `codex/ai-control-flow-20261008` | 3 | `a301a33` | Disable processing in behavior query harness |
| `codex/ai-presentation-audio-20261008` | 1 | `c4890a6` | Add Hype voice and effects fades |
| `codex/archive-openspace-runtime-20260914` | 1 | `9374ef5` | Archive unfinished OpenSpace runtime experiment before Godot refocus |
| `codex/audio-channel-semantics-20261009` | 5 | `7278b15` | Publish source software attenuation for converted sample requests |
| `codex/brain-snapshot-integration-20261008` | 3 | `ab828ed` | Restore native life and level-owned armor checkpoints with semantic identity |
| `codex/camera-primitive-bvh-20261009` | 1 | `12bffed` | Support primitive mesh BVHs in indexed camera queries |
| `codex/camera-sector-index-20261009` | 1 | `08520b7` | Use native indexed sector queries for source cameras |
| `codex/camera-shift-alpha-20261008` | 1 | `37ffdc6` | Support source camera shift-alpha getter |
| `codex/camera437-audit-20261008` | 1 | `c8432db` | Implement model 437 camera shift getters |
| `codex/death-fall-static-sol-20261008` | 2 | `1fd6b1e` | Record final Manor source reconstruction checkpoint |
| `codex/dialogue-control-handoff-20261008` | 1 | `0d8a769` | Hold dialogue input through close fade |
| `codex/inactive-character-banks-20261009` | 1 | `321d0b1` | Suspend inactive native character payload banks |
| `codex/intro-armor-camera437-20261008` | 2 | `2a33866` | Bind source camera position publishers and no-card states |
| `codex/intro-camera-export-gate-20261008` | 1 | `5403166` | Seed SourceCamera sector history from source resolver |
| `codex/inventory-elements-animations-20261008` | 2 | `87485e1` | Implement source inventory motion |
| `codex/level-transition-current-main-20261007` | 3 | `f635f94` | Preserve camera selector in shared session state |
| `codex/level-transition-fixes-20261007` | 2 | `bc6754d` | Fix named actor transition placement |
| `codex/loading-screens` | 1 | `8d56068` | Add Godot loading presentation |
| `codex/manor-tunnel-static-20261008` | 1 | `76e397a` | Connect source Manor tunnel AI to native level transitions |
| `codex/manor-visual-gmt-diffuse-20261008` | 1 | `e970638` | Preserve source visual diffuse AI calls |
| `codex/menu-destinations-20261008` | 5 | `12db1a5` | Resolve deferred settings nodes by instance ID |
| `codex/native-mip-texture-export-20261008` | 1 | `bdc8113` | Export source texture mip chains natively |
| `codex/new-game-dialogue-gate-sol-20261009` | 5 | `36f66af` | Import expression helper in gate compiler regression |
| `codex/noncamera-ai-interactions-20261008` | 4 | `e793693` | feat(ai): support Action_WaitInteger polling |
| `codex/raw237-visual-runtime-20261008` | 2 | `e94ed4b` | Implement native visual diffuse state |
| `codex/save-ai-catalogue` | 27 | `01db3f8` | Record raw237 scene-service integration progress |
| `codex/save-currency-semantic-binding` | 2 | `b53ebfe` | Validate imported save quantities as integral numbers |
| `codex/save-global-dsg147` | 4 | `f7d0120` | Restore optional Global intro latch from saves |
| `codex/save-global-progression-mapping` | 1 | `35ae6e7` | Import saved item-zero balance |
| `codex/save-startup-sol-20261009` | 2 | `5edaab6` | Require registered source camera before loaded-game readiness |
| `codex/session-recovery-20261008` | 1 | `d94f347` | Make initial load failure recovery lifecycle-safe |
| `codex/shield-opacity-20261009` | 1 | `699bfb3` | Preserve shield cutouts across actor opacity changes |
| `feature/godot-level-transition-sound-audit` | 5 | `786e5c7` | Stabilize shared sound resources across levels |
| `feature/godot-level-transitions` | 4 | `a01fb88` | Use stable identities for shared source materials |
| `fix/hud-atlastexture-crop` | 1 | `c4ef393` | Crop HUD fills with native AtlasTexture regions |
| `fix/load-restore-position-20261008` | 1 | `11800e1` | Report imported save contact-step drift |
| `fix/restore-float32-boundary-20261008` | 1 | `d062fe3` | Allow float32 rounding at restore boundary |
| `integration/save-persistence-fixture-20261009` | 3 | `fa08f32` | Adapt save persistence fixtures to explicit selection and native gold |
| `integration/static-armor-ai` | 1 | `a5a5640` | Import shared Hype armor catalog |
| `original-save-restore` | 2 | `bce394e` | Restore authentic manor gate save state |
| `research/hud-artwork-mapping` | 2 | `5551edf` | Resolve HUD currency counter font and actor binding |
| `sol-loading-native-20261009` | 5 | `b2a5fce` | Measure parked payload paths and serialized section costs |
| `sol-manor-training-static-oct08` | 3 | `579e68e` | Preserve camera flag operand binding order |
| `spike/csharp-ai-backend` | 3 | `72b8f0f` | SPIKE: C# AI backend findings |
| `ui/font-cache-load-order` | 3 | `ae65f7f` | Retain source HUD layout evidence for the planned presentation asset |
| `ui/inventory` | 5 | `bc4fd51` | Use manual Tab inventory default before GUI focus handling |
| `ui/main-menu` | 4 | `ae395d6` | Record bounded main menu parse and visual evidence |
| `ui/main-menu-fidelity` | 2 | `2133a89` | Compose imported menu with preserved manor routes and inherited scene overrides |
| `ui/manor-presentation-pre-integration` | 7 | `32257ce` | Preserve fractional advances in native dialogue font |
| `ui/manor-screen-space` | 5 | `234643b` | Record native font metric evidence and New Game integration boundary |
| `ui/menu-settings-20261007` | 5 | `3588a5c` | Export source-backed English credits menu |
| `ui/pause-menu` | 3 | `2047ea0` | Compose original Esc pause menu in real game sessions |
| `work/ambient-condition124` | 3 | `dd545df` | Correct camera sector publication from recovered final-child pointer |
| `work/gogoud-key-gate-static-20261008` | 5 | `8ff318a` | Connect both source key pickup camera switches and sector refresh |
| `worker-manor-camera-dialogue-static-20261008` | 5 | `b12752b` | Connect source style5 key dialogue presentation and completion |

## Broken ref diagnostic

```
ref: refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0
storage: loose file .git/refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0, 0 bytes, mtime 2026-09-21 01:42:51.992713503 -0400
packed-refs entry: 0
0
value: <empty file, no object id>
reflog: none (.git/logs/refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0 absent)
git rev-parse --verify: warning: ignoring broken ref refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0 fatal: Needed a single revision
git cat-file -t: warning: ignoring broken ref refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0 fatal: Not a valid object name refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0
fetch error before: fatal: bad object refs/codex/turn-diffs/checkpoints/0b6da14c09b216219274e2ecc1f5ccbe83a5f1a9b4dc241bef47fc4212f93c2b/6348d3f362e611c4ae3da38e2c5df591063bd2c3759f1062be357fc3c2e6bd7d/1789969371978/223493b6-15ea-4c40-922b-4e1a596f52d0 / error: github.com:UnderSampled/astrolabe.git did not send all necessary objects
empty ref files under .git/refs: 1
git update-ref --no-deref -d <ref>: error: cannot lock ref '<ref>': unable to resolve reference '<ref>': reference broken
git refs verify: error: <ref>: badRefContent
```

The ref is an empty (0-byte) loose file that the Codex turn-diff tool left
behind. It has no object id. It is the only broken ref, and it makes every
`git fetch origin` fail with `fatal: bad object <ref>`; `--negotiation-tip`
does not avoid it. Native `git update-ref -d` refuses to delete a broken ref,
and this pass did not delete raw `.git` files, so **the ref is still present**.
The remedy, for UnderSampled to run: `rm -- '.git/<ref>'` (exact path above), then
`git fetch origin`.

## Additions from the development-copy retirement (2026-11-13)

These are also **archival only, not applied**. See the
[retirement receipt](../zephyrus-devcopy-retirement-2026-11-13.md).

| File | Bytes | sha256 | Source and why not applied |
|---|---|---|---|
| `new-game-load-game-wip.patch` | 71180 | `2d08268cd0abf6bbaf00d5bfdf0bd55cfaa9ae33c0390b7c9df0846568371eaa` | The uncommitted index and worktree diff of the retired `output/worktrees/new-game-load-game` (base `d1e1140`), also held by `refs/keep/astrolabe-retired-20261113/new-game-load-game-wip-2726b89f0efcb5487984b9279d972a418e449c66`. 384/484 added lines are already in `main`, and the rest conflicts with newer save/menu work. |
| `intro-camera-source-pass-5commits.patch` | 268159 | `5da104485d1250d7a2a7d1ccc4bdbdbb2f003175a31a1565130ec149fa1bfc76` | `git format-patch main..` of the retired clone's `codex/intro-camera-source-pass-storage-20261007-1`: 7 commits, 2 of them patch-equivalent to `main`. The 5 unique 2026-10-07 mode-zero camera commits are 70–89% present in `main` and superseded by later camera work. Held by `refs/keep/astrolabe-retired-20261113/clone-intro-camera-source-pass/*`. |

Apply either for review only, on its base (`git switch --detach <base>` then
`git apply` or `git am`).

**UnderSampled's font edit** (`counter.font.tres.*`, 737,199 B, sha256
`2293abaffe95be7f66833e7c1e689dbb5332267fc41fabed4966c14005f390a7`) is not
committed: it embeds game-derived glyph image data (`PackedByteArray`). The
file is kept in `output/dialogue-handoff-backup-20261104/`. Its only
difference from the current generated
`godot/generated/hype/shared/hud/en/counter.font.tres` (sha256 `c6a62927…`) is
where `fixed_size = 21` sits:

```
22d21
< fixed_size = 21
25a25
> fixed_size = 21
```

The current converter output already carries the edited value.
