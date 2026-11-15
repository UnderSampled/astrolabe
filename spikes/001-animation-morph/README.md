# 001: animation-morph — original frame meshes as native morph targets

**Status: IN PROGRESS (checkpoint 1, 2026-11-15 08:35 EST). Not production.
Nothing here is activated in the converter or the game; classic stays the default.**

Developer: Claude Code executor launched with `--model claude-fable-5-2 --effort
xhigh`, no fallback-model argument (read from the executor's argv at start). The
server-effective effort is not exposed to the worker and is not inferred.

## Question

Can the original per-frame meshes of a character channel be converted, offline
and reproducibly, into native Godot morph targets (ArrayMesh blend shapes keyed
by AnimationLibrary tracks) without changing the faithful default, with user
edits that survive regeneration and a runtime Original/Remaster choice?

## Checkpoint 1: first material findings (before any large abstraction)

### Established baseline: what "faithful" is

Original engine (static reading of the local Ghidra export, `hype-decomp`):

- The displayed frame is an integer: `frame = speed * elapsed_ms / 1000`
  (unsigned integer division, `GAM_PlayAnim` advance at `00433c00`), capped at
  the clip's frame count.
- `00436810` admits interpolation between that frame and the next only when the
  global `DAT_00610b54` (or `DAT_00610b58`, kind-6 samples only) is nonzero. The
  startup reader `00406430` reads the INI key `UseAnimationInterpolation` and then
  stores **0** to both `DAT_00610b54` and its default `DAT_00610b50`. Only the AI
  procedures 346/347/348 (`InterpolationReset/Off/On`, handler `00544370`) can set
  it, and none of the 37 converted levels' generated scripts contains a site for
  them (`grep` over `godot/generated/hype/levels/*/ai`: 0). `DAT_00610b58` has no
  writer in the export.
- So the shipped game shows **stepped** poses: channel transforms, opacity and
  the channel's object (frame mesh) all switch at integer frames.
- The engine nevertheless contains a dormant interpolation mode: fraction
  `speed*ms/1000 - frame` (`004368f0`), quaternion/scale/translation interpolation
  of a channel's sample (`004369e0`) when both frames keep the hierarchy, linear
  opacity, and a per-clip **vertex-morph table** (6-byte entries: target object,
  channel, frame, percent; lookup `00432eb0`) evaluated through `004b62b0`. The
  converter records only that table's count (`AnimationClip::morph_count`); its
  payload is not decoded. This is evidence that tweening is a look the original
  authors prepared and shipped disabled, not the shipped look.

Current port (accepted `8ec8bcc` output, read from the saved resources):

- Every pose track is a native value track with nearest interpolation; transforms
  and `active_part` are discrete, and `character.gd` advances playback in
  continuous time, so the pose shown at time `t` is source frame
  `floor(t * fps)`. That is the same stepped behaviour.

Default mode therefore means: stepped, frame meshes switch at `k / fps`.
Tweening is an opt-in modernization.

### What the frame meshes really are (manoir + brigand, 93 rigs, 2131 clips)

A character is a set of rigid channel parts. 507 of 1268 channels show more than
one mesh over their clips (bending limbs, faces, cloth). Compared by ORIGINAL
point index (Rete models; the converted Godot meshes are unrolled corner lists
and no longer carry indices), the frame-to-frame mesh swaps that clips really
play fall into these classes (weighted by frames on which a swap happens):

| Relation under point-index identity | Swap frames | Share |
| --- | ---: | ---: |
| exact: same oriented triangles, same corner UVs, same material | 2,990 | 8.4% |
| uv_animated: same triangles, corner UV values differ (mostly 1 to 16 texels) | 5,612 | 15.8% |
| retriangulated: same points, some triangles differ (flipped quad diagonals) | 9,802 | 27.5% |
| material_switch: same geometry, different material/texture | 5,889 | 16.5% |
| mirrored winding | 61 | 0.2% |
| unrelated: different point count or element structure | 10,835 | 30.4% |
| to/from a sprite-only or empty slot | 367 | 1.0% |

Consequences:

- **Texture + vertex count nominates far more than is identical.** Point indices
  are stable across a limb's frame set, but the artists re-mapped UVs per frame
  and the exporter re-triangulated bent quads. A Godot blend shape carries only
  position/normal/tangent and shares topology, UVs, colours and material with its
  base, so only the `exact` class can be a parity representation.
- The exact class covers 42,382 of 394,257 frame samples (10.7%) in multi-mesh
  channels of this sample; 12 of 93 rigs have at least one exact group. Everything
  else must stay on the original frame path (mixed representation).
- `uv_animated` and `retriangulated` frames can only become morph targets
  lossily (base UVs and topology). That is an opt-in look, measured, never the
  default.
- `material_switch` is a texture-swap animation (faces, eyes), not a morph.

### Reuse of the existing design (no new framework)

- `docs/astrolabe/variants.md` section 2 (presentation modules; original frames
  always ship) and section 4 (modernization as a separate folder with alternate
  AnimationLibraries and inherited scenes) are used as written.
- The runtime already selects among named libraries on one AnimationPlayer
  (`""` and `restored/`) and re-seeks to the same time when it switches
  (`character.gd`); the spike's alternates are additional named libraries on an
  inherited actor scene. No registry, no settings framework.

## Checkpoint 2 (2026-11-15, after the first working proof): settled scope

UnderSampled, relayed by the controller: "Ok. No skeletal this round, but enable
tweening."

- **Dropped this round:** skeletal fitting, weights, bone tracks and any fit
  library setup (no Dem Bones work).
- **Finish:** the working morph preview, safe fallback, the manual-edit and
  regeneration proof, and an artifact-backed verdict. Broader coverage and the
  shaded 1/255 differences are documented as limits, not fixed exhaustively.
- **Add:** functional opt-in tweening in the native alternate animation and
  preview, with a visible control beside faithful playback, exercised on real
  clips. Faithful sampling and timing stay the default. Tweening is
  presentation only: no gameplay, event, frame-clock or collision change.
  Switching keeps clip identity, phase and loop boundaries. No interpolation
  through incompatible geometry, and a stepped fallback is never labelled
  tweened. Part transforms follow the documented source conditions; no source
  sampling is assumed that the source does not show.

State at this checkpoint (all on real accepted assets, nothing canonical written):

- `convert.gd` wrote 20 morph meshes, 497 stepped and 507 tweened alternate
  clips and 7 inherited actor scenes for Hype, Gogood, the pigeon and the crow.
- `verify.gd`, stepped morph against classic, what is drawn compared triangle by
  triangle: Hype 20,850 samples over 382 clips, Gogood 4,626/54, pigeon
  1,020/31, crow 816/30: **0 mismatching**; through `character.gd`'s own advance
  1,017 + 1,280 + 696 + 652 steps: 0 mismatching.
- Rendered (llvmpipe): unshaded control pixel-identical at every source frame;
  lit pass differs by at most 1/255 on a handful of pixels.

### Plan from here (superseded by checkpoint 2 where they differ)


1. `convert.gd`: exact groups to ArrayMesh blend shapes + `morph` library
   (stepped, parity) and tolerance-gated `smooth` library (opt-in).
2. Verify every frame and between frames (vertices, normals, UV, colour,
   material, transform, visibility), then pixel-compare renders.
3. User-owned override + regeneration + invalidation, edit/save/reload, runtime
   toggle, same-path pack truth test, costs.
4. Stretch: bounded skeletal fit with a tolerance gate.
