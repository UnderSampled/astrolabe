# Animation frame meshes, the original's interpolation switch, and tweening

Findings behind [spike 001](../../spikes/001-animation-morph/README.md)
(2026-11-15). The spike is isolated: nothing here is active in the converter or
the game. This note keeps what is true about the SOURCE and the accepted data,
independent of the spike's tooling.

## What the shipped original does between frames

Read statically from the local Ghidra export, checked against the PE
instructions for the small bodies. Not run. Clean rewrites of the helpers are in
hype-decomp `d1175ab` (`src/actor/animation_interpolation.c`).

- The frame a state shows is an integer:
  `frame = speed * elapsed_ms / 1000` (unsigned integer division, `00433c00`),
  capped at the clip's frame count.
- `00436810` admits interpolation toward the next frame only when the global
  `0x00610b54` is nonzero (or `0x00610b58`, which admits kind-6 samples only and
  has no writer in the export), the clip has more than one frame, and the next
  frame uses the same hierarchy table. At the last frame the next frame is
  frame 0, and only when the state's next state is itself.
- `00406430` reads the INI key `UseAnimationInterpolation` and then stores 0 to
  both `0x00610b54` and its restore value `0x00610b50`. Procedures 346 to 348
  (`InterpolationReset/Off/On`, `00544370`) are the only writers that can set
  it. No generated script of the 37 converted levels has a site for them
  (searched for `4-346`, `4-347`, `4-348` and the names; untyped fragments are
  not covered by that search).
- So the shipped game is **stepped**: channel transforms, opacity and the
  channel's object all change at integer frames. The port's accepted clips do
  the same (nearest value keys, `floor(t * fps)`).
- The dormant mode, for the record: fraction `speed * 0.001 * elapsed - frame`
  clamped to [0, 1] (`004368f0`); `00436990` pairs a sample with the next
  frame's sample in the same column and requires the same channel and kind;
  `004330f0` interpolates object-kind samples only; `004369e0` blends a
  sample's quaternion, scale diagonal and translation and returns the current
  or next matrix unchanged when either sample has none; opacity is linear.
  A per-clip vertex-morph table (6-byte entries; lookup `00432eb0`; evaluated
  through `004b62b0`) is consulted only in this mode. The converter records
  that table's count (`AnimationClip::morph_count`) and not its payload.
- Read but not rewritten: `00433c00`, `004330f0`, `004369e0`, `00435930`,
  `00406430`, `004b62b0` (not opened).

## What a channel's frame meshes are

A character is a set of rigid channel parts; a channel shows one object slot
per frame. In manoir + brigand (93 rigs, 2,131 clips) 507 of 1,268 channels show
more than one mesh. Compared by ORIGINAL point index (Rete models; the
converted Godot meshes are unrolled corner lists without indices), the 41,984
frame-to-frame mesh changes the clips play (loop wraps of looping clips
included) are:

| Class of the change a -> b | Changes | Share |
| --- | ---: | ---: |
| flip_step: same points; every differing triangle re-triangulates a quad along its other diagonal | 11,492 | 27.4% |
| uv_step: same points and triangles; corner UV values differ (the artists re-mapped the joint per frame) | 6,309 | 15.0% |
| material_switch: same geometry and UVs, another texture | 6,083 | 14.5% |
| count_differs: different point or triangle count | 5,955 | 14.2% |
| material_differs: another texture and other UVs (the points and triangles are the same in every case found) | 5,768 | 13.7% |
| exact: same points, triangles, corner UVs and material | 3,433 | 8.2% |
| empty: one side has no mesh surface | 2,652 | 6.3% |
| mirrored: left/right twin of the part (reversed winding) | 246 | 0.6% |
| same mesh under two slots | 46 | 0.1% |

These counts weigh a pair by how often clips play it. Counted once each: 1,730
distinct ordered mesh pairs (438 flip_step, 323 count_differs, 296
material_switch, 244 uv_step, 219 material_differs, 175 exact, 35 mirrored),
over the 802 meshes that multi-mesh channels show.

Checked and not found in this data: a pair that is the same mesh under another
point numbering (a UV-anchored bijection was searched for); a compatible pair
whose payloads place the two meshes differently; a change involving a mesh with
sprite children or a prelit per-instance mesh; two frames with different
materials that reference the same texture; a pair with another texture whose
triangles also differ.

The two texture-changing classes (11,851 changes) are flipbooks on small
meshes of 4 to 20 points: eye blinks, face shapes, effect quads. Between the
two frame meshes the points do not move at all in 6,549 changes, move up to 5%
of the part's size in 4,680 and more in 622 (59 distinct pairs, all 4 to 12
point effect meshes). On Hype: channels 11 to 13, 26 and 27 (textures `ba02_*`,
`ba03_*`, `ba04_*`), the glow on channel 80 (`xk01*`, another texture every
frame, points move 1.2% of the part at the median) and the 4-point quads of
channels 87 to 89, 130 and 131.

The count_differs class has no point correspondence to offer. On Hype it is
mostly one part with a 12-point and a 16-point version (channels 9, 10, 24, 25,
textures `ea01_4a/4b`, 702 changes); the same part also alternates with its
mirror twin (71 changes).

Consequences for any morph representation:

- Texture plus vertex count nominates far more than is identical. Point indices
  are stable across a part's frame set, but UVs and quad diagonals are not.
- A Godot blend shape carries position, normal and tangent only and shares
  topology, UVs, colours and material with its base (the 4.7.2 build rejects a
  shape that supplies UVs). Only `exact` frames can be shapes of one mesh
  without altering a frame.
- `uv_step` and `flip_step` frames are still the same points. Their points can
  be interpolated while the UVs and diagonals change at the source frame, as
  they do in the original; that is what the spike's transition shapes do.
  A pair must then be judged in one direction (a followed by b), not as a
  member of a group.
- `material_switch` and `material_differs` are texture-swap animations, not
  morphs. Their points could be moved by the same mechanism; the motion
  figures above say how little that would add.
- 2,638 changes are loop wraps of states whose next state is another state.
  A looping preview shows them as a step. In the game the state repeats or
  hands over to its next state there (`character.gd`, `_finish_action_cycle`);
  the original's dormant mode admits the wrap only for a state whose next
  state is itself, and the spike follows that.

## Engine facts measured on Godot 4.7.2 (official build)

From `spikes/001-animation-morph/godot/engine_facts.gd`:

- `ArrayMesh.blend_shape_mode` defaults to RELATIVE, where stored shape data
  are offsets. With absolute shape positions only NORMALIZED mode draws the
  shape at weight 1 (0 differing pixels against the plain frame mesh; RELATIVE
  with absolute data: 25,173 of 65,536 pixels differ).
- Shape names must be registered before surfaces; a shape array with UVs is
  rejected ("Blend shape format must match the main array format...").
- Normals are stored as 16-bit octahedral pairs; decoding and re-encoding moves
  some by one step, so exact meshes have to be assembled from stored buffers.
- A blend-shape or value key with transition 0 in a linear track holds its
  value until the next key (a native per-interval step).
- Inserting a key 0.0001 s before an existing key replaces it once the clip
  time passes about 10 s (key-time equality tolerance is relative).
- Linear interpolation of a `Transform3D` value key alters a sheared key itself
  (0.49 max component error on the test basis); four `Vector3` sub-property
  tracks keep every key exact.
- On a backward seek a discrete track receives the key AFTER the target time.
- A script that defines `_process` has processing switched on when it becomes
  ready; `set_process(false)` before that is undone.
- `ProjectSettings.load_resource_pack` has no unload. After mounting a pack
  over a library path, a live actor keeps its cached library; `CACHE_MODE_REPLACE`
  refreshes the cached instance in place.

## The spike's tween and skinned asset against the dormant mode (2026-11-15)

- The spike's opt-in tween now follows the dormant interpolator's order of
  operations: each channel's pose relative to the frame's hierarchy parent is
  blended (quaternion slerp, stretch and translation linear) and then
  composed. Its earlier component-wise blend of composed matrices shrank
  turning parts by cos(angle / 2); Hype's `state_361` turns parts by 85° in one
  50 ms frame at the landing.
- The source stores a pose as quaternion × symmetric stretch, which is the
  polar decomposition, so a squashed or sheared key keeps its source rotation.
  Gram-Schmidt (`Basis.get_rotation_quaternion`) misreads such a key as a turn.
- The hierarchy table differs between clips for many channels (Hype's ch22 is
  a root in 5,782 frames and a child of ch0 in 656), so a fixed skeleton
  matches the per-frame parenting only at the keys; the shelved skinned
  experiment (branch `spike/animation-boneworks`) added keys from the
  parent-relative curve to follow it in between.
- Neither the vertex-morph table of the dormant mode nor its quaternion
  slerp-versus-nlerp choice was read; the spike uses slerp. Static reading,
  not run.

