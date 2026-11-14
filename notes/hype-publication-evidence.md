# Hype completed-update publication evidence

This note qualifies the smallest original-game observation that can be copied
immediately after the pinned Hype gameplay callback returns. It is a static
source review, not proof that the runtime wrapper reaches the intended return or
that a captured observation came from a completed update.

## Result

For the first comparison, publish **the controlled actor's current action only**
from mutable gameplay state. Read the main actor's 3d data pointer and its
current-action pointer at `data3d+4`, resolve that pointer to the ordered family
member, and copy it inside the post-return wrapper before the main loop advances.
Tag the copy with the prepared input ordinal supplied by the controller.

Keep the following fields out of the completed-update claim:

- The global transform reached through the controlled superobject at `SO+36`
  remains unavailable. The pointer names one matrix, but animation, hierarchy,
  mechanics and helper paths can mutate the aliased matrix. This bounded review
  did not close the complete writer set or exclude every later/asynchronous alias.
- `data3d+0` is the initial/default action. It is useful static or named-fixture
  metadata, not an outcome of the just-completed update.
- Counter `0x00754aa8` and the actor update stamp are guards/provenance only. Both
  are written before actor work and cannot certify completion.
- Transform plus action must not be advertised as one completed tuple while the
  transform writer set is unresolved.

## Layout corroboration

Raymap is the first practical reference. Its `Perso3dData` reader names the first
three pointers initial, current and secondary state in that order, and its
`SuperObject` reader distinguishes the matrix pointers at offsets `0x20` and
`0x24`. This corroborates the selected offsets, but the Hype decompilation below
is authoritative for the pinned build and for runtime writes.

Hype's accessors make the action offsets explicit:

- `FUN_004424d0` reads `data3d+0`, and `FUN_004424e0` writes it.
- `FUN_004424f0` reads `data3d+4`, and `FUN_00442500` writes it.
- `FUN_00442510`/`FUN_00442520` read/write `data3d+8`.

Sources: `reference/raymap/Assets/Scripts/OpenSpace/Object/Properties/Perso3dData.cs:26`,
`reference/raymap/Assets/Scripts/OpenSpace/Object/SuperObject.cs:163`, and pinned
decompilation functions `004424d0`, `004424e0`, `004424f0`, `00442500`,
`00442510`, and `00442520`.

## Current-action writers and update order

The decompilation export has three direct call sites for the exact current-action
setter `FUN_00442500`:

1. `FUN_00433e90` advances animation/action state and writes the selected state at
   line 144. In the same transition branch it finishes matrix work first at
   lines 110–129.
2. `FUN_004355b0` is the forced/action-change path. Lines 19–23 reset action
   bookkeeping and write current and secondary action together.
3. `FUN_00441e50` initializes a newly created 3d-data record to null. It is a
   construction path, not the ordinary per-frame writer.

The callers of the forced/action-change path include reset and gameplay action
machinery (`FUN_00442040`, `FUN_004496d0`, and callers reached from AI). These
calls are ordinary synchronous calls; this review found no worker publication or
deferred action-write queue.

For an eligible perso, `FUN_004499b0` performs the ordinary update. It calls the
animation/action updater `FUN_00433e90` at lines 53–66, then `FUN_004442e0` at
line 67. `FUN_004442e0` synchronously invokes related-actor AI, current-actor AI,
mechanics and contact follow-up at lines 13–22. Action changes requested by those
paths complete before those calls return. The rest of `FUN_004499b0` performs
same-actor follow-up and returns at line 95. An actor skipped by its guards retains
the previous completed action; that is a valid completed observation, not proof
that it changed on every input poll.

The main loop `FUN_004049d0` calls, in order, the gameplay callback through
`PTR_FUN_005e434c`, the graphics-end callback through `PTR_FUN_005e4350`,
`GLI_vEndOfTurnEngine`, and the input callback through `PTR_FUN_005e4344`
(lines 25–30). The verified pointers for the pinned executable are respectively
`0x0044a1e0`, `0x0044a670`, and `0x0044dbd0` for gameplay, graphics end, and
input. The gameplay callback increments the update counter through
`FUN_00426110` and runs actor traversal before returning. The graphics-end
callback leads to buffer swap; the later input callback samples the controls for
the following gameplay update. No current-action setter is present in this
post-gameplay tail.

Therefore, a wrapper that copies the current action immediately after the real
`0x0044a1e0` invocation returns and before `0x0044a670` begins has a
source-qualified completed-update boundary for that field. The wrapper must not
invoke an extra `0x0044a1e0` merely to obtain an observation. It must forward the
intercepted main-loop invocation exactly once, then copy the field after that
original call returns. Gameplay already performs graphics work, so a second or
"pre-render" call would execute another update rather than observe one.

## Checkpoint findings restored from 2026-09-21

These three static/diagnostic findings were written on 2026-09-21 in the
unmerged Codex checkpoint `c11dc5e` ("checkpoint: record live inspection and
full-export gaps") and were missing from this note when it was reorganized on
2026-09-23. They were restored on 2026-11-13. Where they say "testkit", the
live tooling has since moved to Orrery (`392e66a`); the engine addresses,
function roles and limits are source evidence and were not re-verified live.
The commit remains available as
`refs/keep/astrolabe-retired-20261113/detached-head-c11dc5ef8bdbe161525fd6b704fea14313275046`.

### Stopped local actor-guard diagnostic

The shared live reader can report a bounded `StandardGame` snapshot before a
replay begins. It first verifies that `StandardGame+0x0c` names the selected
actor's SuperObject, then retains `+0x10` (last update counter), `+0x1b`, `+0x1c`,
`+0x1d`, and `+0x2a`, alongside the global counter `0x00754aa8`. It reads the
global counter both before and after the bounded capture and rejects a change.

The observed ordinary-update helpers read `+0x1b` (`FUN_00438f20`), the local
two-byte gate at `+0x1b/+0x1c` (`FUN_00438f40`), `+0x1d`
(`FUN_00438f90`), and `+0x2a` (`FUN_00439010`). The report calls only
`+0x1b == 0 && +0x1c == 1` the **local ordinary-update gate**. It deliberately
does not call it "ready" or "eligible": the surrounding SuperObject traversal,
other actor/update conditions, AI scheduling, and a future action outcome are
not established by these stopped bytes. The global/actor stamps are likewise
provenance, not completion fences.

The same capture also retains the surrounding raw traversal branch values:
`0x0060ee10`, `0x007543bc`, callback slot `0x005e9ee0`, and wrapper inputs
`0x005e9ef8`/`0x005e9efc`. `FUN_00406c00` returns the first byte, and a nonzero
value skips ordinary traversal even though the gameplay callback can advance the
global counter. `FUN_004499b0` separately takes a special main-actor path when
`0x007543bc` is nonzero. `FUN_0044ecc0` initializes the slot to `0x0044ed30`,
whose wrapper dispatches only when either retained input is nonzero; an actual
2026-09-21 `manoir` capture instead held direct traversal callback `0x00449d70`.
The report therefore makes the wrapper dispatch condition null unless the
wrapper is actually installed. These are individually reported branch facts—not
a reconstruction of the scheduler, proof that the selected actor is reached, or
a reason to replace the diagnostic's `unproven` admission.

The shared reader provides Orrery a bounded stopped-capture SuperObject
structure to surface when its separate checkout is rebuilt against this
revision: immediate parent/child links and a 64-node parent chain checked
against the current main-tree root at `0x0075701c`. Each declared child list is
bounded at 4,096 entries and checked for count, first/last, sibling and
child-to-parent reciprocity; the root, actor, callback and proof chain are
re-read before publication. A detached null-parent chain remains an explicit
structural result. When the callback slot is exactly `0x00449d70`, the result
also reports the raw kind-4 `Perso+0x14` condition used by `FUN_0043dbb0` and
the first ancestor whose exact predicate blocks child dispatch. This is
compatibility evidence for a possible recursive path, not proof that the
callback ran, that the actor was eligible, or that an update completed.

### Capture-local identity and lifetime

The main-actor chain is evidence for one capture, not an actor lifetime handle.
The current reader resolves the list root anew for each capture and rejects a
root replacement during a single bounded read. That detects a persistent changed
root before it is traversed, but it cannot detect an ABA cycle that restores the
same numeric addresses before the next post-gameplay observation.

The relevant static lifecycle review first used Raymap for the layout, then
checked complete code spans for 22 selected lifecycle functions against the
pinned installed executable. The research decompilation input has a different
whole-file SHA-256, but those selected `.text` spans match the executable with
SHA-256 `048ff4f4f0447a1f54a5a73ff588df78b484015c78df99a8f2d7acd3469df7da`.
This corroborates the following limited claims; it is not a whole-binary match or
an installed runtime experiment.

- `00443260` allocates the 20-byte list entry, `004432c0` inserts it under
  `00756e70`, and `00443450` can independently replace the entry's `+4`
  superobject pointer. The list entry is not the actor allocation identity.
- `004fc660` allocates a superobject and its separate `SO+36` global matrix.
  `004fc880` can copy a superobject's content while retaining the destination
  matrix allocation, and `00466390` writes matrix contents in place. A stable
  matrix pointer does not establish stable actor meaning.
- `00438e10` passes `SO+36` to `004425a0`, which stores the graphics alias at
  graphics data `+112`. Any future transform writer analysis includes that alias.
- `004373b0` can detach an object before destruction; `004374e0`, `00437540`,
  `00441f70`, and `004fc8e0` retire related perso/graphics/superobject/matrix
  allocations on separate paths. `004ae390` resets a whole allocation block, and
  `00409ad0` invokes block/channel cleanup during teardown, so watching only
  individual destructors would miss a pool-reset retirement.

Consequently, the post-gameplay replay hook may reject changed/null root links,
SO kind/phase mismatch, or a *previously established* invalidation latch. It
does not presently establish uninterrupted object lifetime. A stronger profile
needs a monotonic replay-epoch latch at the allocator/block-reset and selected
role-removal layers, checked before every dereference and never cleared by
replacement. Those candidate interception points require their own pinned-byte,
ABI, calling-convention, path-coverage, cleanup, and synthetic reuse tests before
installation. Do not use current pointer equality, equal values, type tuples, or
frame stamps as a substitute.

### Post-gameplay raw transform profile: diagnostic only

The same callback interval is technically well-defined for an **owned raw
transform snapshot**: after `0x0044a1e0` returns at `0x0044a5f7`, before the
graphics callback (`0x0044a670..0x0044a6ed`) and the next input callback
(`0x0044dbd0..0x0044dda7`). The current testkit has a bounded offline
`RawBoundaryTransformSnapshot` which preserves a matrix pointer, header flags,
declared exact length, and copied bytes. It accepts only the observed full
88-byte SuperObject matrix form with its 32-bit uncompressed (`0x80`) flag, then
calls Astrolabe's shared transform reader; it neither rereads game memory nor
implements a second matrix decoder. Animation-style compact POS records are not
valid at this live pointer. The native testkit wrapper writes one independent
diagnostic sidecar before the existing action-row publication marker; owned
synthetic i386 tests cover distinct rows, null/sentinel pointers, malformed
full records, partial publication, and unwritten sidecars. That proves the
wrapper's bounded synthetic behavior only—no Hype live-run has accepted a raw
matrix capture.

This is deliberately **not** a `CompletedUpdate` transform profile. A hierarchy
refresh provides a strong candidate writer: `HIE_fn_vPushSuperObjectMatrix`
(`0x004fcc60`) copies its current stack matrix to `SO+0x24` through
`POS_fn_vCopyMatrix` at `0x004fcd0b..0x004fcd16`; actor paths
`0x0044a0d0` and `0x00449d70` invoke it around actor work. The graphics alias is
also direct: `0x00438e10` passes `SO+0x24` to `0x004425a0`, which stores it at
graphics `+112`. But generic POS copy/multiply/translation writers accept
arbitrary destinations, the traversal callback is indirect through
`0x005e9ee0`, and the available decompilation executable is not whole-file
identical to the pinned target. The writer/alias set and post-return mutation
set are therefore open.

Before a wrapper may normalize a raw snapshot into `GlobalTransform` evidence,
hash matching target spans must cover the main-loop sequence, gameplay/graphics/
input callbacks, every selected traversal branch, `SO+0x24` and graphics `+112`
accesses, and generic POS calls whose destination can alias either pointer. The
live wrapper must also revalidate all three callback slots, copy only the
fixed 88-byte supported record, preserve the observed thunk ABI, and reject a
changed actor/root/matrix pointer or malformed transform before publication.
Contact remains separately unavailable: no Hype-owned final contact owner,
predicate, and writer profile have yet been established. Raw snapshots remain
diagnostic until all of those gates are independently proven.

#### Pinned target span profile

The following are target-only SHA-256 hashes from the installed executable with
the required whole-file SHA-256. Ranges are inclusive virtual addresses in its
`.text` mapping. They make the candidate review reproducible, but do **not** yet
show that the non-identical static decompilation has matching bytes or close a
points-to/writer analysis.

| Scope | Inclusive range | Bytes | Target SHA-256 |
| --- | --- | ---: | --- |
| Main loop | `004049d0-00404a65` | 150 | `a09d828ea6d65aa9f37d2ea8f1d83467cd994cb9be71cb1be9e13b4eebd61711` |
| Outer call sequence | `00404a48-00404a5e` | 23 | `bb50d9570dccf20c95d125eefcb3306c7c7fb434726e0bd7782f8c4beb584261` |
| Gameplay callback | `0044a1e0-0044a5f7` | 1,048 | `02a5070972931e8a27d7bbc5a3ff16cce748796573ddc9937d89c43403bc8229` |
| Graphics callback | `0044a670-0044a6ed` | 126 | `f45bfcf72b6068e88aea9c3ee5f94975c429faae4fa3147f23cca19421798a09` |
| Input callback | `0044dbd0-0044dda7` | 472 | `a5b419e822ca070ef5cd3435b4cd50837264b52daaa4343d1e37992ddb599348` |
| Actor update | `004499b0-00449c53` | 676 | `6af1f23e6f67a396372a8906d7c24f21c5c6d15653ff3225b0614a91ec9b2f14` |
| Direct traversal | `00449d70-00449f89` | 538 | `de2d61aae63221a59ad4187686c83a1c1752929b877828f6a5dcbf78886e5071` |
| Traversal dispatch | `00449f90-0044a0ca` | 315 | `7b757648be2b78d6229e1e98125e5fb3dfc35e7f0549a954c10e71e1ef5a0224` |
| Actor callback | `0044a0d0-0044a1d9` | 266 | `1ea2b3549cdcfa3db31f93d965cbfd8c1464745a27f6c6cea09b172e4205cf9f` |
| Action updater | `00433e90-00434522` | 1,683 | `f2efa6453152c3110eb95de0deae5118151d8a57e968817a7067715c5a7beb72` |
| Hierarchy push | `004fcc60-004fcd16` | 183 | `bfc7587f9c1d063fda22c1caf0b9ef3cbe8094d6a18747bd1f97bfca5621ab93` |
| Hierarchy refresh | `004fce00-004fce42` | 67 | `b4a74420fdf6ce8bbdbe950692632b7b559f8e876b9ce25d57c411207b944db8` |
| Graphics alias | `00438e10-00438e31` | 34 | `c61294b79ba3fad91ae67a64e9fc1148876aa012cf12819e417fe3d0ed5fe4d7` |
| Alias store | `004425a0-004425ab` | 12 | `057c4298db92e41f65f2079fb936036cf7ec0dbfd8366e18e556e86994f7638e` |
| Static matrix setter | `00466390-004663ae` | 31 | `a01181d15668bb0a2aef26fb05aadbeafe0221a12ad13f3384a95e734f4031a3` |
| SuperObject allocation | `004fc660-004fc875` | 534 | `d92f4d61be2d543f91ffb882cd35bee32876a3f0867d310d7df6d0ef617601fd` |
| SuperObject copy | `004fc880-004fc8b6` | 55 | `3011439e4702b419fefda6fa1a15667e4465e97fdfbe7cc5a974135c0b7e804a` |
| Generic POS copy | `004b9120-004b91de` | 191 | `a3e7c6daeee244d4e82ed06b62ea81531c65ef5ae8993558eb5aff2643bcae1f` |
| Generic POS translation | `004bb350-004bb389` | 58 | `76587a1598afd2c2771502911c1100f7d4dec736999b0873329d6e907d38b488` |
| Generic POS multiply | `004bba60-004bc2cb` | 2,156 | `451d2c635b5771c3f8df022e81c8dc5ead26814c6711e92a6817352065d3846e` |

## Runtime acceptance still required

The runtime implementation must independently prove that it wraps the actual
main-loop call site at `0x00404a48`, runs after the original call exactly once,
copies the selected closure before the next main-loop stage, and associates the
copy with the correct prepared input ordinal. It must reject a changed executable
or hook profile. A stopped-byte snapshot remains `StoppedBytes`; this source
qualification cannot promote an arbitrary pause into a completed observation.

The first accepted record should expose current action as completed and report
global transform as unavailable with the reason above. A later transform claim
requires a closed writer/alias analysis plus runtime acceptance evidence. Source
review alone also does not prove absence of external modification, injected code,
or a wrapper bug.

## Evidence and limits

The executable identity is SHA-256
`048ff4f4f0447a1f54a5a73ff588df78b484015c78df99a8f2d7acd3469df7da`.
The earlier byte-span comparison found the live installed bytes equal to the
static executable for the main loop, gameplay callback, actor updater, mechanics,
graphics-end and input spans. See
`TestResults/physics-clock-investigation-20260920.md` and its adjacent JSON.

This review did not control Hype, install a hook, or produce fresh behavioral
evidence. It did not exhaust all matrix writers, qualify screenshot presentation,
or claim that every actor updates on every poll. The selected action definition
and family relationship remain invariant comparison data; only the actor's
current selection is qualified here as a mutable completed-update field.
