# 001: animation-morph — original frame meshes as native morph targets, with opt-in tweening

**Verdict (2026-11-15): VALIDATED as an isolated spike, with the limits listed
here. Nothing from it is active in the converter or the game, and the original
stepped frames stay the default.**

| Question | Result |
| --- | --- |
| Can original frame meshes become native Godot morph targets that draw exactly what the original frames draw? | **Validated** for the frames that qualify. 0 differences in what is drawn over 27,312 compared samples of 497 clips. Few frames qualify: 110 of 802 meshes. |
| Can compatible frames tween as an opt-in look, without changing any source frame, the timing or gameplay? | **Validated** on the tested data. 18,558 of 41,984 mesh changes (44.2%) now move between source frames. Every other change keeps the original stepped frames, with a stated reason. |
| Do user edits survive regeneration? | **Validated.** User-owned scenes, materials and clips keep their bytes and their effect; an override whose base lost what it uses is refused, never repaired. |
| Can Original/Remaster be switched at runtime? | **Validated in the preview**, with the alternates at their own paths. A same-path resource pack is a one-way, load-time choice. |
| Stand-up stutter (UnderSampled, 2026-11-15) | **Two causes found and fixed:** the close-up camera snapped at every source frame (a capture fault), and the part transforms shrank through large turns (an animation fault; now rigid, parent-relative). Morph and transform compose correctly; what remains is listed [below](#the-stand-up-stutter). |
| Can the forest of part meshes become one native, editable skinned character? | **Validated as a preview asset** for the four actors, with stated limits: one `Skeleton3D` from the known channel transforms drives two merged, rigidly skinned meshes (blend shapes kept), sprites on bone attachments, and exact-normal copies shown only on stretched keys. Every source frame of every clip matches the original in vertices and in rendered pixels (worst 4 px over 8/255), and the tween matches the per-part tween. Frame-mesh variants are still switched, now by leaf bones; draw calls rose (75 against 25 for Hype). Not wired into the game. [Details](#the-merged-skinned-asset). |
| Is this a resource improvement? | **Not shown.** The alternates sit beside the original frames; the merged asset's own cost is measured [below](#cost). |
| Skeletal fitting (stretch) | **Not attempted.** No bones or weights are inferred; the merged asset reuses the source's own channel transforms, one rigid bone per part. |

What each part of this work is:

- **Isolated spike (runs today).** A preview project under the ignored
  `output/spikes/animation-morph/`, built from hash-checked copies of the
  accepted converter output. Four actors are converted: Hype, Gogood, a pigeon
  and a crow. The correlation ledger covers the Manor and the Brigand forest
  (93 rigs, 2,131 clips).
- **Game integration: none.** No file in `src/`, `godot/` or `disc/` was
  written. The game's `character.gd` does not know the alternates, and the
  merged skinned scene is a standalone presentation asset without the
  gameplay nodes (contact areas, configuration banks) of the accepted actor.
  [What an integration needs](#limits-and-what-an-integration-needs) is listed
  at the end.
- **Source research: static only.** What the original engine does between
  frames was read from the decompilation and never run. The clean rewrites
  (hype-decomp `d1175ab`) were not compiled.
- **Remaining coverage.** 35 of 37 levels are not correlated. In the tested
  data 55.8% of mesh changes stay stepped; the reasons are counted
  [below](#what-still-steps-and-why).

## Look at it

```sh
# Interactive preview (needs a display). Hype's reference clip:
spikes/001-animation-morph/run.sh preview --rig a6c988d014633c1f --state 361
# Other actors: Gogood c9e7e8f35924bf99, pigeon 2abd369493b72a4d, crow 6b4c8190b4de5682
```

The window has **Original frames (default)** and **Morph targets (same
poses)** buttons, a **Tween between source frames (opt-in)** switch, a clip
list, Pause and **Slow motion 1/4**. Keys: `1` original, `2` morph, `T` tween,
Left/Right clip, Space pause, `.` one source frame, `S` slow motion. The status
text says what is really playing: how many mesh changes of the clip tween, and
how many stay stepped and why.

Videos, all rendered natively by Godot from the game's own assets at the same
clip time, camera and light (under `output/spikes/animation-morph/renders/`,
private, not in Git):

| File | Shows |
| --- | --- |
| `hype-standup-whole-fixed-camera-slow4x.mp4` (and `-normal.mp4`) | **The stand-up fix.** Hype `state_361` from the landing (frame 96) to the end, one fixed camera, 4x slower (12 native samples per source frame at 60 fps). Original, the tween before this fix (final-run-2) and the tween now |
| `hype-standup-legs-slow4x.mp4` (and `-normal.mp4`) | The upper legs from frame 101. Left: the reported capture (final-run-2 tween, camera re-aimed at mesh AABBs every sample). Then, under one fixed camera: the original, the tween now on the separate parts, and the tween on the merged skinned asset |
| `hype-merged-asset-whole-slow4x.mp4` (and `-normal.mp4`) | **The merged skinned asset.** Original, the tween on the separate parts, and the tween on the merged skinned scene, same clip time and camera |
| `hype-merged-asset-original-frames.mp4` | The merged asset with the original stepped frames against the original, one sample per source frame, and in orange where they draw differently (nothing visible since the sprite fix) |
| `hype-tween-before-vs-now-arm-slow.mp4`, `…-legs-slow.mp4` | **The proof of the fix.** Hype `state_361`, close on one arm (channel 18) and on the upper legs (channels 22, 23), 1/4 speed. Four panels: original, the first tween design, the tween now, and in orange where the two tweens draw differently |
| `hype-tween-before-vs-now-arm-realtime-60fps.mp4`, `…-legs-realtime-60fps.mp4` | The same close-ups at normal speed, 60 Hz, two loops |
| `hype-tween-before-vs-now-limbs-{slow,realtime-60fps}.mp4`, `…-whole-{slow,realtime-60fps}.mp4` | The same four panels with all four limb parts in view, and the whole actor |
| `hype-original-vs-tweened-realtime-60fps.mp4`, `hype-original-vs-tweened-slow.mp4` | Original against the tween now, normal speed and 1/4 speed |
| `{gogood,pigeon,crow}-original-vs-tweened-{realtime-60fps,slow}.mp4` | The same pair for the other actors |
| `hype.mp4`, `gogood.mp4`, `pigeon.mp4`, `crow.mp4` | Original, stepped morph and tween side by side (the frames behind the pixel statistics) |
| `hype-faithful-vs-tweened.mp4`, `hype-faithful-vs-tweened-realtime-60fps.mp4` | Kept unchanged from the first design, for comparison: here the limbs still step |
| `samples/hype-before-vs-now-arm-frame39-mid.png`, `samples/hype-before-vs-now-legs-frame38-mid.png` | One instant half-way between two source frames: the orange panel marks the sleeve, and the upper legs, where only the tween now has moved the points |
| `samples/hype-before-vs-now-arm-frame39-at-source-frame.png` | The same view at a source frame: no orange, all three draw the same |
| `samples/preview-controls-hype-tween.png` | The preview's controls and status text |

The arm, legs and limbs close-ups below (`hype-tween-before-vs-now-*`) were
captured with the camera that re-aimed at mesh AABBs; they show the snap
diagnosed in [the stand-up stutter](#the-stand-up-stutter), and their tween is
the final-run-2 one. Every `.mp4` has a `-contact.png` sheet beside it. The orange panel is a
per-pixel comparison of two native renders, made by a shader in the same
Godot run; no frame is synthesized.

## The observation, the cause and the fix

UnderSampled, after the first version: "there were definitely parts that had the
same textures but did not tween together."

**Cause.** The first design tweened only frames that could be blend shapes of
one mesh. A Godot blend shape carries positions and normals only; UVs,
triangles and material belong to the base mesh. So two frames had to agree in
every corner UV and every triangle to share a mesh. On Hype's limbs the points
and the texture are the same from frame to frame, but most pairs differ in one
of two small ways:

- **UV step.** The artists re-mapped the UVs of a joint per frame, typically by
  3 to 11 texels.
- **Diagonal flip.** A bent quad is split along its other diagonal in the next
  frame. The four points are the same.

Those pairs were classed as incompatible and kept stepping. They were 42.4% of
all mesh changes in the tested data.

**Fix: transition shapes.** For a frame mesh *a* that is followed by a
compatible mesh *b*, the converter writes one more mesh: *a*'s own surface,
plus a blend shape `to_<b>` that holds *b*'s point positions and normals in
*a*'s corner order. During the interval the points move from *a* to *b*. At
the next source frame, mesh *b* itself is shown. So the UVs and the diagonals
change exactly when the original changes them, and every source frame still
shows the unmodified original frame mesh. Nothing is interpolated except point
positions and normals.

A pair qualifies only on ORIGINAL point indices (from the Rete models, since
the converted Godot meshes are unrolled corner lists): the same point count,
the same material, and triangles that are equal or differ only by pure quad
diagonal flips. Texture plus vertex count is only what nominates a pair.

**Hype's reference clip `state_361`** (131 frames at 20 fps, the clip of the
videos): 98 mesh changes. 16 tweened before, 72 tween now.

| Channel | Frames | Meshes (slots) | Class | Before | Now |
| ---: | --- | --- | --- | --- | --- |
| 18 | 2 → 3 | 14 → 16 | UV step: 28 corner UVs differ, up to 11.4 texels | stepped | points tween, UVs step at frame 3 |
| 18 | 4 → 5 | 16 → 18 | diagonal flip: 1 quad of 20 triangles | stepped | points tween, diagonal flips at frame 5 |
| 19 | 4 → 5 | 15 → 17 | UV step: 28 corner UVs, up to 11.4 texels | stepped | tween |
| 22 | 38 → 39 | 28 → 30 | UV step: 99 corner UVs, up to 3.2 texels | stepped | tween |
| 23 | 102 → 103 | 29 → 37 | diagonal flip: 2 quads of 35 triangles | stepped | tween |
| 23 | 103 → 104 | 37 → 39 | exact | tween | tween |
| 12 | 4 → 5 | 12 → 112 | another texture and other UVs | stepped | stepped (texture flipbook) |
| 26 | 8 → 9 | 11 → 131 | 3 points against 4 | stepped | stepped (no point correspondence) |
| 19 | 130 → 0 | 21 → 15 | diagonal flip, at the loop wrap | stepped | stepped (the state does not loop to itself) |

The full list is `run.sh diagnose --rig a6c988d014633c1f --clip state_361`
(saved as `project/report/diagnose-hype-state_361.txt`). The 26 changes that
still step in this clip: 16 with different point counts and 8 with another
texture, all on the small face parts of channels 12, 26 and 27, and 2 at the
loop wrap.

**Before and after, tested data** (Manor + Brigand, 93 rigs, 2,131 clips,
41,984 mesh changes; a mesh change is one channel showing another frame mesh
at the next source frame, loop wraps of looping clips included):

| Class of the change a → b | Changes | Share | Tweened before | Tweened now |
| --- | ---: | ---: | ---: | ---: |
| Diagonal flip (`flip_step`) | 11,492 | 27.4% | 0 | 9,861 |
| UV step (`uv_step`) | 6,309 | 15.0% | 0 | 5,673 |
| Texture swap on the same geometry and UVs (`material_switch`) | 6,083 | 14.5% | 0 | 0 |
| Different point or triangle count (`count_differs`) | 5,955 | 14.2% | 0 | 0 |
| Another texture and other UVs (`material_differs`) | 5,768 | 13.7% | 0 | 0 |
| Same points, triangles, UVs and material (`exact`) | 3,433 | 8.2% | 3,024 | 3,024 |
| One side has no mesh (`empty`) | 2,652 | 6.3% | 0 | 0 |
| Mirror twin of the part (`mirrored`) | 246 | 0.6% | 0 | 0 |
| Same mesh under two slots (`same_mesh`) | 46 | 0.1% | 0 | 0 |
| **Total** | **41,984** | | **3,024 (7.2%)** | **18,558 (44.2%)** |

These counts weigh a pair by how often clips play it. Counted once each, 857
of 1,730 distinct mesh pairs are in the three tweenable classes, and 254 of
the 802 meshes that multi-mesh channels show have a transition mesh. The
first checkpoint's "42,382 of 394,257" counted repeated frame samples of
exact groups, not unique meshes; as unique meshes that is 110 of 802.

For the four converted actors:

| Actor | Mesh changes | Tweened | Stepped |
| --- | ---: | ---: | ---: |
| Hype | 9,852 | 5,356 | 4,496 |
| Gogood | 1,565 | 582 | 983 |
| Pigeon | 77 | 63 | 14 |
| Crow | 60 | 53 | 7 |

### What still steps, and why

Tested data, 23,426 changes. For each reason the ledger also says how far the
points move between the two frame meshes, relative to the part's size: that is
all a tween could have added.

| Reason | Changes | Point motion |
| --- | ---: | --- |
| Texture swap on unchanged geometry and UVs | 6,083 | 5,343 do not move at all; 704 move up to 5% of the part size; 36 more |
| Different point or triangle count | 5,955 | no point correspondence |
| Another texture and other UVs | 5,768 | every one is the same points and triangles; 1,206 do not move, 3,976 move up to 5%, 586 more |
| One side has no mesh | 2,652 | nothing to move |
| Loop wrap of a state that does not loop to itself | 2,638 | compatible pairs, held by the source rule below |
| Mirror twin (reversed winding) | 246 | moving the points would fold the part through a plane |
| Same mesh under two slots | 46 | nothing changes on screen |
| No sample in the next frame, or another hierarchy table | 38 | held by the source rule below |

The two texture classes are flipbooks on small meshes of 4 to 20 points:
blinking eyes, face shapes and effect quads. The texture change is the
animation there. They are left stepped; their points could be moved by the
same mechanism if that look is ever wanted, and the table says how little
there is to gain.

Hype's own remaining stepped changes, by part:

| Channels | Part (by its textures) | What changes | Changes |
| --- | --- | --- | ---: |
| 9, 10, 24, 25 | `ea01_4a/4b` | 12-point and 16-point versions of the part (702); mirror twins (71) | 773 |
| 11, 12, 13, 26, 27 | `ba02_*`, `ba03_*`, `ba04_*`: eye blink and face flipbooks, 3 to 6 points | texture swaps and point-count changes; points move at most 3.6% of the part | 758 |
| 80 | `xk01*`: a 10-point glow effect | another texture and other UVs; points move 1.2% of the part (median) | 1,719 |
| 81, 87, 88, 89, 130, 131 | 4-point effect quads | texture swaps, points do not move; one 8-point to 4-point change | 66 |
| 28, 72, 73 | `lc*` | 26-point and 31-point versions | 16 |
| several | a part appears or disappears | one side has no mesh | 363 |
| several | loop wraps of states that do not loop to themselves (797); another hierarchy table (4) | held by the source rule | 801 |

So not every same-texture pair can morph: the `ea01_4a/4b` part alone has 773
changes between meshes with different point counts or reversed winding.

### Checks for a correlation that is too strict

Each was searched for in the tested data and not found:

- the same mesh under another point numbering (a UV-anchored point bijection
  was searched for every pair without a shared triangle);
- a compatible pair whose two payloads place the meshes differently;
- a mesh change involving a mesh that the converter cannot treat (sprite
  children, per-instance prelit mesh);
- two materials that differ but reference the same texture;
- a pair with another texture whose triangles also differ.

`tools/test_correlate.py` holds 24 synthetic cases for the classifier
(reordered and rotated triangles, UV table reindexing, seam swaps, flips,
rewired triangles, mirrors, duplicates, counts, materials, permuted
numbering): 24 of 24 pass. `run.sh guard-test` feeds the converter a plan that
mislabels a UV-step pair as exact; the converter compares the stored buffers
itself and refuses.

## The stand-up stutter

UnderSampled, on the slow legs video: "it looks like the legs are tweening, I
think, but the pose stutters as he stands back up. Or maybe it's the zoomed in
camera." Then: "the rotation interpolation issue is noticeable and needs to be
fixed", and the question whether the part transform and the tweened vertices
are composed properly.

Hype `state_361` jumps (frames 30 to 40), is airborne (75 to 100), lands
crouched (102 to 104) and stands back up (105 to 128). `run.sh stutter` traces
that window at 12 samples per source frame (`godot/trace.gd`: every drawn
vertex, the part transforms and the camera aim) and checks it
(`tools/stutter_check.py`). Four candidate causes were measured separately:

| Candidate | Finding | Verdict |
| --- | --- | --- |
| The close-up camera | `render.gd --follow` re-aimed every sample at the merged mesh AABBs of the two upper legs. A mesh's AABB is fixed per mesh, so it jumps whenever the next transition mesh is shown: from frame 111 to 118 and 127 to 129 the aim drifted about 70 mm inside each source frame and snapped back 40 to 55 mm at every boundary, 20 times a second (about 20 px at the legs' zoom). The legs themselves move continuously there. | **Cause, in the capture.** The aim now follows the drawn vertices. The animation was not changed for it. |
| The part transforms | The component-wise blend of transforms composed to the actor root shrinks a turning part by cos(angle / 2) at mid-interval. Per 50 ms source interval the clip turns parts by 85° at the landing (frame 102), 53° on the first stand-up interval (103) and 44° at 128 to 129: the arm shrank to 76% and the legs to 90% for one interval, a visible pulse. Elsewhere in the tested clips the blend would shrink a part to 1.3% (a near half turn). | **Cause, in the animation. Fixed** (below). |
| The composition of morph and transform | A morphing part is drawn as `channel(t) · placement · points(t)`. The placement is identical for the two meshes of every admitted pair (the correlation refuses others as `placement_differs`), the points are the frame meshes' own local points, and the shape weight and the transform use the same clip fraction. Measured on the drawn vertices: no vertex moves backwards along its path, and after the fix the drawn in-between shape deforms exactly as much as the local morph alone (0.738 against 0.737 at the landing). Before the fix the composition did compound: the transform blend added 0.07 of collapse to the legs' morph and 0.23 to the arm. The mesh changes are not hidden rigid turns: a best rigid fit explains only 26 to 41% of their point motion. | **No separate fault.** It compounded the transform blend, which is fixed. |
| Source timing | The source keys themselves are uneven while he rises: the torso moves 99, 153, 135, 193, 172 and then 58 mm per frame (frames 111 to 117). Linear tweening keeps that. The blink parts (channels 26, 27, 3 against 4 points) and a face texture still step. | **Genuine source motion**, kept. No easing or re-timing was added. |

**The rotation fix.** An admitted interval now does what the original's
dormant interpolator does: the pose relative to the frame's source parent (the
clip's hierarchy table, now exported by `correlate.py` as `tween_parents`) is
blended as rotation (slerp), stretch and shear (linear) and translation
(linear), then composed through the parent's own interpolated pose. A channel
whose parent is held or absent blends its composed pose the same way. The
tracks stay native: four linear Vector3 tracks per channel (basis columns and
origin), every source key kept exactly, plus sub-keys sampled from that curve
where it bends more than 0.5% of a column or 2 mm (1, 2, 4, 8 or 16 straight
segments; a parent gets at least as many as any child it carries, so joints
share key times). The original stores a pose as rotation times a symmetric
stretch, so the polar factor is its rotation: a squashed or sheared key (for
example channel 12 in `state_73`) keeps its source rotation and its shear
blends linearly.

**Focused check** (`run.sh stutter`, frames 100 to 128):

| | Camera aim snap beyond 3 in-frame steps + 4 mm | Worst column ratio at mid-interval | Distortion added to the morph | Backtracking |
| --- | --- | --- | --- | --- |
| Tween now, aim on drawn vertices | none | 0.995 | 0.004 | 0 mm |
| Final-run-2 tween (red baseline) | — | 0.760 (channel 18, frame 102) | 0.231 (channel 20, frame 102) | 0 mm |
| Earlier aim on mesh AABBs | 33 mm (frame 102), 30 mm (117) | | | |

**What remains, and why.** At the landing the upper legs change frame mesh 28
→ 36 with half a metre of non-rigid point motion (the knee folds); linear point
morphing narrows that part to 74% for one 50 ms interval. That is the morph
itself, not its composition, and removing it needs a deformation model of the
part (skeletal fitting), which this round does not do. The blink and texture
steps and the uneven source timing above are the source's own.

**Toward skeletal assets.** The pieces a later skeleton would need stay
available and unbaked: the per-frame source hierarchy and therefore every
local pose (`tween_parents` plus the composed keys), the original point
correspondence of each transition mesh, and source keys that are bit-exact in
the tracks; the sub-keys are derived and counted per clip
(`tween_transform_subkeys`). A Godot `Skeleton3D` would interpolate bone
rotations natively without sub-keys, but its bone poses have no shear: the
source's symmetric stretch keys (such as the squash above) would need a scale
approximation or a non-bone track there.

## The merged skinned asset

UnderSampled: merging compatible parts is the point of this exercise, as one
skeleton driving bones that replace the parts and their transforms. `run.sh
skin` (`godot/skin.gd`) writes a standalone scene per actor beside the morph
alternates, from the **known** channel transforms and part meshes: no bone is
inferred and no weight is fitted.

What the Hype scene holds (`…/hype__1670a51e/52fee926d907/skinned/`):

| Piece | What it is |
| --- | --- |
| `Skeleton` (`Skeleton3D`, 351 bones) | a bone per source channel (101) in the source parent hierarchy where it holds (42 keep a parent, 59 are roots); a "shape" child (67) where a key's stretch is sheared, so `R·U·D·Uᵀ` is exact with native rotation and scale; a leaf bone (183) per frame mesh, scale 1 shown and 0 hidden |
| `Body` (skinned `MeshInstance3D`) | the 122 frame meshes without a transition, merged: one surface per material (70), every vertex 100% on its leaf bone, in bind space |
| `Morphs` (skinned `MeshInstance3D`) | the 61 frame meshes with transition shapes, merged (4 surfaces) with 236 native blend shapes in bind space |
| `skinned`, `skinned_smooth` (two `AnimationLibrary`) | per clip: position, rotation and scale tracks on the bones, the leaf bones' stepped scale tracks, and in the tween library the blend-shape tracks of `Morphs` (107 in `state_361`, 42,013 in all) |
| 148 stretch copies (hidden `MeshInstance3D` on `BoneAttachment3D`s) | see Normals below |
| 27 sprite views (on `BoneAttachment3D`s) | the source's camera-facing sprites, including Hype's face (below) |

So morph deformation survives as editable blend shapes and tracks on the
merged mesh, alongside skinning. What it does not remove is frame switching:
42 of Hype's 62 drawing channels show more than one frame mesh, and 5,823 of
the 8,703 merged vertices (67%) belong to frame meshes other than each
channel's largest. Those variants differ in UVs, triangles, point count or
material, which a blend shape cannot carry, so they stay separate geometry
inside the merged mesh, switched by the 183 leaf bones at the source frame.

How it is built:

- **Bones from known transforms.** A channel's bone hangs under the source
  parent the channel has most often in the clips' hierarchy tables, kept only
  where that parent is keyed, and still or tweened, wherever the channel
  tweens. Its pose is the local transform `parent⁻¹ · channel` split into
  position, rotation and per-axis scale (plus the shape child for shear).
- **Clips.** `skinned` holds the original stepped frames. `skinned_smooth`
  interpolates bone poses natively (position and scale linear, rotation
  slerp), parent-relative. The source hierarchy differs between clips (Hype's
  ch22 is a root in 5,782 frames and a child of ch0 in 656), so each bone is
  also keyed at the per-part tween's curve sub-keys (and, under a shape bone,
  at eighths of each tweened interval). Source-frame keys are decomposed
  exactly; only derived keys may choose, inside a nearly uniform stretch, the
  axes nearest the previous key.
- **Sprites are not merged.** Godot orients a billboard per mesh instance, so
  a camera-facing quad cannot live inside a skinned mesh. Each sprite (with
  its `sprite.gd` views) is copied onto a `BoneAttachment3D` of its channel's
  bone and shown by a stepped `visible` track. Hype's face is one: the first
  version of this asset dropped all sprites as "runtime helpers", which is
  what made its face render wrong (the helmet's interior showed through). The
  vertex checks skipped the same nodes and could not see it.
- **Normals.** Godot skins a normal with the bone matrix itself, not its
  inverse transpose, so merged geometry is lit exactly only on keys where the
  skin matrix scales every direction alike. 2% of Hype's keys stretch a part
  unevenly (squash-and-stretch clips such as `state_160`, up to 22× against
  the rest pose; effect quads). A frame mesh whose channel does that is
  merged and also kept as a separate copy on its channel's bone: a stepped
  `visible` track shows the copy and the leaf bone hides the merged geometry
  on exactly those keys (and the tween intervals touching them), where Godot
  lights an ordinary instance with the proper normal matrix. This is the
  default; `skin.gd --merge-stretched` drops the copies (2 merged meshes plus
  the sprites) and accepts approximate lighting on the stretched keys.
- **Not merged:** the drop-shadow stand-in and the restored-configuration
  parts (`reset_part_*`), which `character.gd` adds and swaps at runtime.

**Vertex-level checks** (`run.sh verify-skin`: CPU skinning as Godot does it,
bone global pose × bind × vertex, normals by the same matrix; copies and
sprites through their bone and node transforms, normals by the inverse
transpose):

| Actor | Mesh instances before → after | Bones (channel / shape / leaf) | Merged: vertices, surfaces, shapes | Stretch copies, sprite nodes | Source frames checked | Mismatches (parts shown, positions, normals, UVs, colours, materials, sprites) | Max position / normal error | Tween vs per-part tween |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Hype | 239 → 177 (2 merged) | 351 (101 / 67 / 183) | 8,703, 70+4, 236 | 148, 27 | 389 clips, 7,095 frames, 10,963,659 vertices, 7,667 sprite views | 0 of each | 0.15 mm / 0.6° | 1.5 mm |
| Gogood | 336 → 199 (2 merged) | 145 (45 / 36 / 64) | 4,038, 21+7, 105 | 62, 135 | 58 clips, 1,625 frames, 1,685,304 vertices, 2,258 sprite views | 0 of each | 0.04 mm / 0.6° | 3.1 mm |
| Pigeon | 23 → 24 (2 merged) | 47 (15 / 10 / 22) | 588, 5+1, 15 | 22, 0 | 31 clips, 340 frames, 42,780 vertices, 0 sprite views | 0 of each | 0.00 mm / 0.5° | 1.9 mm |
| Crow | 18 → 18 (2 merged) | 44 (16 / 11 / 17) | 312, 7+1, 5 | 16, 0 | 30 clips, 272 frames, 34,176 vertices, 0 sprite views | 0 of each | 0.01 mm / 0.4° | 0.4 mm |

Mesh instances count every `MeshInstance3D` in the scene; the stretch copies
are hidden except on stretched keys. The tween column samples ¼, ½ and ¾ of
every interval of the six clips with the most tweened changes plus Hype's
`state_361`. Tolerances: 0.5 mm, 1°.

**Rendered checks** (`run.sh render-check`: the merged scene and the reference
drawn by Godot at the same time, camera and light; pixels whose largest
channel differs by more than 8/255):

| Comparison | Samples | Worst frame |
| --- | ---: | ---: |
| Hype `state_361` frames 96 to 130, merged vs original, lit | 35 | 1 px |
| The same, unshaded | 35 | 1 px |
| Hype `state_160` (squash, up to 22×), merged vs original, lit | 10 | 4 px (62 px with `--merge-stretched`) |
| Gogood `state_29` (135 sprite views in the actor), merged vs original, lit | 167 | 4 px |
| Hype `state_361` frames 96 to 130 at quarter frames, merged tween vs per-part tween | 140 | 7 px |

Before this round the same stand-up comparison showed Hype's face region in
orange (`samples/hype-merged-original-frames-check.png`); the squash
before/after is `samples/merged-normals-state_160-f3-before-top-now-bottom.png`.

**Native editing** (`run.sh edit-skin`): a user scene inheriting the merged
scene, saved by one process under `overrides/animation-morph/skinned/`, with a
tinted material override on a merged surface and one bone's rest moved. In a
fresh process: 6 of 6 checks pass (it references the generated meshes rather
than copies, carries both edits, leaves other bones alone, has the generated
libraries and plays them). The generator then re-ran on the same inputs: the
merged asset is byte-identical, the user scene untouched, and the 6 checks pass
again.

## What "faithful" is

**The shipped original is stepped** (static reading, not run; details in
[the research note](../../notes/research/animation-frame-meshes-and-tweening.md)).
The displayed frame is the integer `speed * elapsed_ms / 1000`. The engine has
an interpolation mode, with its own vertex-morph table per clip, but startup
forces its switch to 0, and no converted script calls the three procedures
that could turn it on.

**The accepted port output is stepped too**: nearest value keys, and
`character.gd` shows source frame `floor(t * fps)`.

So the default is stepped original frames, and both alternates are opt-in:

| Presentation | AnimationPlayer library | What it is |
| --- | --- | --- |
| Original frames (default) | `""` (the accepted clips) | untouched |
| Morph targets | `morph` | another representation of the same stepped poses: frames of one exact group are blend shapes of one mesh, keyed without interpolation |
| Tween | `smooth` | the opt-in look: points and part transforms move between source frames |

### What tweening does and does not do

- At every source frame time the tweened clip draws exactly what the original
  clip draws.
- Between two source frames, a compatible mesh change moves its points
  linearly. UVs, triangles, materials, vertex colours, visibility, opacity and
  texture switches keep their source-frame steps.
- A part's transform is interpolated only where the original's own (dormant)
  interpolation would admit it: more than one frame, the same hierarchy table
  in both frames, the channel in the same column with an object sample and a
  matrix in both, and at the loop wrap only when the state's next state is
  itself. A mesh change tweens only inside such an interval, so points never
  move while their part's transform is held.
- It is presentation only. The runtime's clip clock, frame index, cues,
  collision and actor movement are untouched; the preview drives every mode
  through `character.gd`'s own advance.
- A stepped fallback is never labelled as tweened: each clip carries its
  counts, and the preview prints them.

- On an admitted interval a part turns rigidly relative to its source parent,
  as the original's dormant interpolator blends a local pose (rotation slerp,
  stretch and translation linear) before composing the hierarchy; see
  [the stand-up stutter](#the-stand-up-stutter). Until 2026-11-15 the spike
  blended the composed matrices component-wise, which shrank a part by
  cos(angle / 2) mid-interval (24% for the 85° turn at Hype's landing).

`correlate.py --transform-policy part` drops the hierarchy-table and column
conditions (the port's transforms are already in one space). It changes about
50 intervals for Hype and is not the default.

## Run it

Everything goes through one driver. It reads the accepted converted project
and writes only under `output/spikes/animation-morph/`.

```sh
R=spikes/001-animation-morph/run.sh
# Build side
$R setup        # copy the Manor and Brigand character closure, hash-checked
$R rete         # source models with original point and UV indices
$R scan         # which frame mesh each channel shows at each source frame
$R correlate    # classify every mesh change; write the conversion plan
$R diagnose     # ledger: every mesh change, tweened or stepped, and why
$R cases        # classifier edge cases
$R facts        # Godot 4.7.2 facts the converter relies on, measured
$R convert      # meshes, alternate libraries, inherited actor scenes
$R skin         # the merged skinned asset (skeleton, two merged meshes, two libraries)
$R guard-test
# Proof
$R verify; $R verify-tween; $R verify-skin; $R edit-skin; $R stutter
$R render; $R render-stutter; $R render-merged; $R render-check; $R controls; $R cost
$R edit-reload; $R pack-toggle; $R override-setup; $R override-demo
$R check-base; $R summary
```

Needs: `. ~/.local/share/astrolabe-dev/env.sh` (the driver sources it), the
accepted generation of `8ec8bcc` in `godot/`, the game data in `disc/`, and a
copy of the converter built from `8ec8bcc` at
`output/spikes/animation-morph/astrolabe-8ec8bcc.bin` (sha256 `be2af1fa…a3e9`).
The working tree's own converter is not used, because the tree holds an
unfinished flight draft. `SPIKE_LEVELS="manoir brigand"` selects the levels.
`render-before-after` needs the first design's library, which exists only in
this workspace (`known-good-1002/`).

A full run from an empty output directory was done for the first design
(2026-11-15 10:02); the second design was re-run in place
(`logs/final-run-2.log`). This round re-ran in place, on the final code:
`correlate`, `convert`, `skin`, `cases`, `verify`, `verify-tween`,
`verify-skin`, `edit-skin`, `stutter`, `override-demo`, `controls`, `cost`,
`check-base`, `render-stutter`, `render-merged` and `summary`; after the
sprite and normals fix (second Opus round): `skin`, `verify-skin`,
`edit-skin`, `render-check`, `render-merged`, `render-stutter` and `cost`
(the per-part steps above were unaffected and not repeated). Not re-run this
round: `setup`, `rete`, `scan`, `facts` (inputs unchanged), and `render`,
`render-before-after`, `guard-test`, `edit-reload`, `pack-toggle` and
`override-setup` (their results above are final-run-2's).

### Inputs

| Actor | Rig key | Family | Accepted library |
| --- | --- | --- | --- |
| Hype | `a6c988d014633c1f` | `fix:/families/1` | `res://generated/hype/levels/manoir/characters/hype__1670a51e/52fee926d907/animations.res` |
| Gogood | `c9e7e8f35924bf99` | `level:/families/27` (manoir) | `…/manoir/characters/gogood__bd8663b7/cbaf4488e7e5/animations.res` |
| Pigeon | `2abd369493b72a4d` | `level:/families/35` (manoir) | `…/manoir/characters/PIGEON__9905ec6e/b1a673e26a05/animations.res` |
| Crow | `6b4c8190b4de5682` | `level:/families/48` (brigand) | `…/brigand/characters/py__9be4a22f/06ed3fde26b1/animations.res` |

17,093 copied files were checked against the accepted generation's manifest
(`generated/astrolabe-manifest.json`, sha256 `457e0ef4…0a70`) and checked again
after all runs: none changed.

### What the converter writes

All native Godot resources, under the preview project
(`output/spikes/animation-morph/project/`):

```
modern/animation-morph/                       generator-owned
  manifest.json                               per file: inputs, hashes, signature
  levels/<level>/characters/<family>/<rig>/
    meshes/exact_<slot>.mesh.tres             ArrayMesh, one blend shape per further frame
    meshes/tween_<slot>.mesh.tres             ArrayMesh, frame a + shapes to_<slot b>
    morph.animations.res                      AnimationLibrary, stepped
    smooth.animations.res                     AnimationLibrary, tweened
    actors/<actor>.tscn                       scene inheriting the accepted actor scene
overrides/animation-morph/                    user-owned, never written by the generator
generated/                                    hash-checked copy of the accepted output
```

The inherited actor scene adds the alternate mesh nodes beside the original
part nodes and attaches the two libraries under the names `morph` and
`smooth`, next to the default library. For the four actors: 83 meshes (13
exact-group meshes, 70 transition meshes with 242 shapes), 497 stepped and 506
tweened clips, 7 actor scenes, written in about 31 s.

The meshes are assembled from the stored surface buffers of the accepted
frame meshes, because Godot stores normals as 16-bit octahedral pairs and a
decode and re-encode moves some of them. `blend_shape_mode` is NORMALIZED
with absolute shape data. One small script (`tween_parts.gd`, 29 lines) lets
a clip name which transition mesh of a channel is shown; all geometry and
motion is in ArrayMesh and Animation resources.

## Verification

Units are model units in 32-bit floats; "identical" means bit-equal values.

**Stepped morph against the original** (`verify`). What is drawn is compared
triangle by triangle: positions, normals, UVs, colours, material and the part
transform.

| Actor | Clips | Frames | Samples (3 per frame) | Mismatching | Whole actor | Runtime advance | Max position / normal error |
| --- | ---: | ---: | ---: | ---: | --- | --- | --- |
| Hype | 382 | 6,950 | 20,850 | 0 | 0 of 590 | 0 of 1,017 | 0 / 0 |
| Gogood | 54 | 1,542 | 4,626 | 0 | 0 of 606 | 0 of 1,280 | 0 / 0 |
| Pigeon | 31 | 340 | 1,020 | 0 | 0 of 268 | 0 of 696 | 0 / 0 |
| Crow | 30 | 272 | 816 | 0 | 0 of 222 | 0 of 652 | 0 / 0 |

**Tween** (`verify-tween`), Hype (Gogood, pigeon and crow: also 0 rigid
failures and 0 mismatches; worst joint 3.5, 2.0 and 2.0 mm):

- **At source frames:** 7,094 frames of all tweened clips; part transforms and
  drawn triangles identical to the original in every one; whole actor 0 of 516
  differing.
- **Between frames:** 21,282 sample times. Where a transform is admitted
  (398,259 checks, 314,010 of them relative to a source parent) the live pose
  is a rigid in-between, judged with the polar rotation rather than the
  generator's formula: basis columns stay within the two source poses (worst
  ratio 0.9905), the rotation stays on the shortest arc (0.49° worst) and
  advances with the clip fraction (0.24° worst), and the joint stays on its
  source segment (4.3 mm worst): 0 failures. The earlier component-wise blend
  would have shrunk a column to 0.013 of its length there. Elsewhere the
  held key (112,980 checks), max error 0. 2,149,482 mesh-state checks (which
  node is shown, shape weights, original part hidden or shown): 0 wrong.
  Vertex positions equal the blend of the two original frame meshes through
  the corner map: max error 1.5e-8 over 232,680 vertices. UVs equal frame
  *a*'s: 0 of 4,120 differ.
- **Loop wrap:** 0 mismatches; 45 mesh changes tween across the wrap, 1,193
  stay stepped.
- **Through the runtime's own advance:** 1,742 steps, clip position and frame
  index identical to the original clip, 12 wraps.
- **Declared against observed:** the per-clip counts the preview prints equal
  what the check observed (9,852 changes, 5,356 tweened, 4,496 stepped).

**Rendered** (`render`; software GL, 384 px panels, same time, camera and
light). The numeric checks above are the parity proof; the pixels are a
cross-check and are not exact everywhere:

| Actor, clip | Unshaded: morph / tween at source frames | Lit: morph / tween at source frames |
| --- | --- | --- |
| Crow `state_22` (12 frames) | identical / identical | 4 of 12 identical, at most 1/255 on 6 px / 4 of 12, 1/255 on 3 px |
| Pigeon `state_23` (12) | identical / identical | 0 of 12, 1/255 on 18 px / 0 of 12, 1/255 on 24 px |
| Gogood `state_29` (167) | identical / identical | 98 of 167, 1/255 on 5 px / 30 of 167, 1/255 on 6 px |
| Hype `state_361` (131) | 125 of 131, at most 3/255 on 36 px / 120 of 131, 3/255 on 36 px | 123 of 131, 2/255 on 33 px / 43 of 131, 2/255 on 35 px |

The lit differences are consistent with the blend-shape path re-encoding
normals (measured: up to 0.003° per normal). Hype's unshaded differences remain on a few frames; clearing
the alternates' bounds did not remove them. The likely cause is draw order
between coincident surfaces, which was not confirmed. So the rendered result
is "within 3/255 on at most 36 of about 6,000 drawn pixels", not exact.

**Preview controls** (`controls`, a scripted run of the visible buttons):
every switch keeps the clip, the clip time and the source frame index.
Default clips of Hype, Gogood, pigeon and crow in this round: 452 switches
across 24 loop wraps, 0 failures. In final-run-2 (preview unchanged since):
Hype `state_361` 68 switches and a user-owned crow scene 84 switches, 0
failures. The merged skinned scene is not in the preview yet; its clips were
exercised by `verify-skin`, `edit-skin` and the renders.

## User edits and regeneration

Ownership is by folder. The generator writes `modern/animation-morph/` and
never anything else; the user owns `overrides/animation-morph/`. A user
override is an inherited scene, a material or an AnimationLibrary that
references generated alternates. Identity is the logical path (level, family,
rig, slot), separate from content hashes: the manifest records the hashes, and
`overrides.gd --adopt` records what each user file uses.

Four overrides were made through the real (headless) Godot editor: a scene
inheriting the generated actor scene, a tinted material on one alternate mesh
node, and an edited copy of one clip in a user library. Two predate the tween
redesign.

| Step | Generator verdict per user file | User bytes | Effect in a fresh process |
| --- | --- | --- | --- |
| The generator itself changed (first design → transition shapes) | 4 compatible, 2 compatible after regeneration | unchanged | tint and edited clip still applied |
| Regenerate, same inputs | 12 of 12 compatible | unchanged | applied; generated files byte-identical |
| Regenerate without the tween alternate | 6 compatible, 2 compatible after regeneration, 4 refused | unchanged | compatible ones applied; refused ones fall back to the generated scene |
| Regenerate after a correlation change that removes a shape the crow overrides use | 8 compatible, 4 refused | unchanged | refused with the reason ("blend shape slot_5 no longer on …"); the pigeon overrides still apply |
| Regenerate with the original correlation | 12 of 12 compatible | unchanged | applied; generated files byte-identical again |

A refused override is left untouched on disk; the preview shows the generated
scene and a warning. Nothing is merged into user files, and nothing the user
owns is rewritten.

Limit found: the editor stores the blend-shape weights of every blend-shaped
node of the base in an inherited scene. An editor-made override therefore
names all tween nodes of its actor, and is refused when the tween alternate is
withdrawn even if the user only touched one node.

**Editing generated resources** (`edit-reload`): a user copy of a generated
mesh and of a generated clip were changed through the Godot API (a vertex of a
shape, a shape name, a key value, an added key), saved, and read back in a
second process: 11 of 11 checks pass, and the generator's files were not
touched.

## Runtime toggle and the same-path pack

- **Works:** alternates at their own paths, attached as named libraries on one
  actor. The switch hides what the alternates add, plays the same clip from
  the chosen library and seeks to the same time. This is how `character.gd`
  already swaps to its `restored/` library.
- **Same-path resource pack** (`pack-toggle`, measured on 4.7.2):
  `load_resource_pack` has no unload. After mounting a pack over the library's
  path, a live actor keeps its cached original library, and its scene lacks
  the alternate nodes the replaced clips need. A same-path pack is a choice
  made before loading, and returning to the original needs a restart.

So build-time generation plus a runtime choice is a workable hybrid, at the
cost of keeping both loaded.

## Cost

Measured in fresh processes (`run.sh cost`, this round); this is not a
saving. The merged scene draws every merged surface every frame, hidden frame
meshes included (collapsed to a point by their leaf bone), plus the visible
sprites and copies, so Hype draws 75 calls where the parts drew 25; merging
surfaces that share a texture, or a texture atlas, would be the next step if
draw calls matter. Its memory is mostly the two libraries (the tween keys the
curve's sub-keys) and the hidden stretch copies.

| | Hype original | Hype with alternates | Crow original | Crow with alternates |
| --- | ---: | ---: | ---: | ---: |
| Scene load | 4.9 s | 8.6 s | 0.35 s | 0.47 s |
| Static memory | 156 MB | 307 MB | 7.6 MB | 10.3 MB |
| Nodes | 1,574 | 1,659 | 128 | 133 |
| One animation advance (original / morph / tween) | 82 µs | 89 / 90 / 128 µs | 19 µs | 35 / 28 / 39 µs |
| Draw calls per frame | 25 | 25 in every mode | 9 | 9 in every mode |

| Merged skinned scene | Hype | Crow |
| --- | ---: | ---: |
| Scene load | 4.9 s | 0.06 s |
| Static memory | 373 MB | 5.4 MB |
| Nodes | 369 | 37 |
| One animation advance (stepped / tween) | 50 / 71 µs | 8 / 11 µs |
| Draw calls per frame (original: 25 and 9) | 75 | 8.3 (mean; copies show on some frames) |
| Primitives per frame (original: 438 and 40) | 2,903 | 104 |

The merged scene carries no gameplay nodes, so its load and node figures are
not like for like with the accepted actor.

The microsecond figures are single runs and noisy: the crow's original clip on
the scene with alternates measured 21 µs in the previous run. The tween clip
is consistently the slowest (more tracks: 507 against 331 for Hype's clip).

Library sizes for Hype: original 10.71 MB, `morph` 10.88 MB, `smooth` 12.95 MB;
transition meshes 442 KB, exact-group meshes 46 KB. The alternates add to the
original data, which always ships. A saving would need the alternate to
replace frame meshes, and only 110 of 802 meshes are in exact groups.
Software-GL frame times are not GPU numbers and are not reported.

## Limits and what an integration needs

Not done in this spike:

- **Game integration.** `character.gd` would need the one hook the preview
  uses (hide the alternates' nodes before any clip starts) and a presentation
  setting that picks the library. Contact areas and configuration swaps of
  parts that an alternate hides are untested.
- **Transitions between states.** The last frame of one state into the first
  of the next is stepped, as in the original's dormant mode.
- **Morphing a large fold.** A frame-mesh change is a linear point morph; at
  Hype's landing the legs' knee fold narrows the part to 74% for one interval.
  A deformation model (skeletal fitting) would be needed to do better.
- **Merged asset: stretched keys need copies.** Godot skins normals with the
  bone matrix, so exact lighting on the 2% of keys that stretch a part
  unevenly comes from hidden per-part copies (148 for Hype), not from the
  merged mesh.
- **Merged asset: frame variants and draw calls.** Variants with other UVs,
  triangles or materials stay separate geometry switched by leaf bones, and
  every merged surface is drawn each frame, hidden variants collapsed (75
  draw calls against 25 for Hype). Merging surfaces that share a texture, or
  an atlas, would be the next step if draw calls matter.
- **Merged asset in the game.** It has no contact areas, configuration banks
  (restored parts), AI visibility overrides or drop-shadow stand-in; each would
  need a channel-to-bone mapping in `character.gd`.
- **The original's own morph table.** Its per-clip payload is not decoded, so
  the dormant mode's vertex interpolation is not reproduced or compared.
- **Other levels.** 35 levels are not correlated; only four actors are
  converted.
- **Skeletal fitting.** Dropped for this round.
- **Exact rendered parity.** See the pixel table.
- **A from-scratch run of the current design.** Re-run in place only.

Suggested next step, if this goes further: add the clip-start hook and a
presentation setting behind section 2 of
[variants.md](../../docs/astrolabe/variants.md), generate alternates as an
optional pack at their own paths, and decide the memory question (load
alternates per level on demand) before converting all levels.

## Provenance

- **Developer.** Through the second checkpoint: Claude Code executor launched
  with `--model claude-fable-5-2 --effort xhigh` and no fallback-model
  argument. From 2026-11-15 evening (stand-up stutter, rigid transforms, the
  merged skinned asset, this handoff): Claude Opus 5.5, at UnderSampled's request.
  Server-effective effort is not exposed to the worker.
- **Commits.** Astrolabe `46c4309` and `fe4d780` (checkpoints) and the
  final spike commit that holds this README, all limited to `spikes/001-animation-morph/`,
  `notes/research/animation-frame-meshes-and-tweening.md` and
  `docs/astrolabe/variants.md`. hype-decomp `d1175ab`
  (`src/actor/animation_interpolation.c`, seven coverage rows).
- **Not touched.** The unfinished flight draft in the working tree
  (`src/godot/character.rs`, `src/model/mechanics.rs`,
  `src/openspace/level/mechanics.rs`, `tests/camera_native_semantics.rs`,
  `tests/mechanics.rs`; in hype-decomp `include/hype/dynamics/motion.h` and
  `src/dynamics/type17_flight.c`) is still uncommitted and unchanged.
- **Footprint.** `output/spikes/animation-morph/` is 1.7 GB apparent, 1.5 GB
  allocated (the generated alternates and merged assets are 137 MB of it); no
  other scratch outside the repository is kept, apart from small comparison
  files under the session scratch directory.
- **Reports.** `output/spikes/animation-morph/project/report/*.json`,
  `logs/summary.txt`, `logs/final-run-2.log` (the run before this round),
  `logs/opus-verify-run.log`, `logs/opus-skin-run.log` and
  `logs/opus-final-chain.log` and `logs/opus-round2-chain.log` (this round).
