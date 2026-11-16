# Variants: parity, native, presentation and modernization

The converter produces a faithful, Godot-native base.

- **Gameplay** is one native implementation, matched behaviorally (section 1).
- **Presentation variants** are runtime modules.
- **Modernization** is an override layer.

Generated scripts never carry wrappers or if-parity branches, and the
hand-written core never references a variant.

## 1. Gameplay: one native implementation, matched behaviorally

Astrolabe aims for behavioral parity, not exact simulation parity. A player should see the
same rules, odds, timings and collision outcomes. They are verified against the original
through Orrery, recorded takes and resync. Exact-run reproduction is not a goal.

There are therefore no gameplay parity variants and no intrinsics table. Gameplay uses
Godot's native RNG with the original's distribution semantics, Godot physics, and GDScript's
native numbers.

If exact simulation parity is ever wanted, it would be a separate target, for example a C#
or GDExtension simulation core with 32-bit floats, not a toggle in this one.

### Randomness

Randomness uses Godot's native global RNG, emitted directly in the generated scripts, and
matches the original's distribution exactly. Func_RandomInt (005383e0) truncates real operands toward zero, and 004c58c0
returns `lower + table[i] * (upper - lower) / MAX`, with every table value below MAX and a
truncating division. The result is therefore:

- in [lower, upper) for an ordinary range;
- lower when the bounds are equal;
- in (upper, lower] for a reversed range.

The emitted form is `lower + int(randf() * float(upper - lower))`, with both operands
truncated to integers first. Hand-written choices (the armor piece) also call Godot's RNG
directly. For determinism, routes take `"seed": n` and the game reads `ASTROLABE_SEED`; both
call `seed()`.

## 2. Presentation modules (runtime)

These are eventually exposed in an options UI:

- **lighting**: the parity shader against Godot native, ideally via a global
  shader parameter; today the `astrolabe/rendering/parity_lighting` switch;
- **camera**;
- **sound mixing**;
- **animation blending**;
- **sprites**.

The data under them always ships: vertex colours, original frames.

## 3. Control and camera schemes (runtime modules, longer term)

Recorded, not planned:

- **A modern twin-analogue-stick camera**, with movement and dodging combat.
  Dodging touches gameplay, so it is a player-behavior module.
- **VR** via OpenXR.

## 4. Modernization overrides (future tools)

Upscaled textures, retimed, tweened or redefined animations, and high-res meshes.
They never edit converted output. They live in a separate folder or resource
pack at the same resource paths: resource remaps, alternate
AnimationLibraries, inherited scenes. Re-conversion therefore never clobbers
them, and "classic" is simply the base without the pack.

## 5. Unity

A future Unity target reuses the same split: the same decoded data, with its own
conversion profiles and modules. See the C# / Unity section of the README.

## 6. Spike lessons: animation morph alternates (not activated)

[Spike 001](../../spikes/001-animation-morph/README.md) tried sections 2 and 4
on real clips in an isolated preview project. **Nothing from it is in the
converter or the game**, and the faithful stepped clips stay the default. What
it suggests for a later integration:

- **Stepped is the faithful default.** The original shipped with its own frame
  interpolation switched off
  ([frame meshes and tweening](../../notes/research/animation-frame-meshes-and-tweening.md)).
  Tweening is an opt-in presentation choice.
- **Morph targets alone cover little, and nothing got smaller.** Only 8% of the
  frame-to-frame mesh changes in the Manor and the Brigand are between frames
  that can share one blend-shape mesh. Tweening the other same-point parts
  needs a transition mesh per source frame: the points move, while UVs and quad
  diagonals step at the source frame as they do in the original. That reaches
  44% of the changes. The alternates sit beside the original frames, so they
  cost memory and load time.
- **The existing seams were enough.** An inherited actor scene adds nodes, and
  alternate AnimationLibraries are attached under names beside the default one,
  as `restored/` already is. Switching replays the same clip at the same time.
  No registry or settings framework was needed.
- **A runtime choice needs alternates at their own paths.** A same-path resource
  pack is a load-time, one-way choice: it cannot be unmounted, and a live scene
  keeps its cached classic resources.
- **A clip start is the one hook.** The nodes an alternate adds are hidden before
  any clip plays; the chosen library's clip then shows what it uses.
- **User edits live in their own folder**, as inherited scenes, materials and
  libraries that reference generated alternates. After a regeneration the
  generator reports, per user file, whether everything it uses still exists; an
  incompatible override is refused, never repaired or merged.
- **Tween part transforms as the original would, relative to the parent.**
  Blending matrices already composed to the actor root shrinks a turning part
  (by a quarter for one 85° step of Hype's landing). Blending the pose relative
  to the frame's source parent (rotation slerp, stretch and translation
  linear) and composing it again keeps parts rigid and joints attached. A
  skeleton does this natively.
- **The selected enhancement keeps the original parts.** The opt-in tween
  on the part meshes is the final choice (UnderSampled, 2026-11-16). A merged,
  rigidly skinned version (one bone per source channel, a leaf bone per frame
  mesh, no inferred weights) matched every source frame but was shelved on
  branch `spike/animation-boneworks`: frame variants still switch, sprites and
  stretched parts (Godot skins normals with the bone matrix itself) need
  separate nodes, and it drew 3x the draw calls.
- **Open before any integration:** contact areas and configuration swaps of the
  parts an alternate hides, the memory cost of keeping every alternate loaded,
  and levels beyond the Manor and Brigand.
