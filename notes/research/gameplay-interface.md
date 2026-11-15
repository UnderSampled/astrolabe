# GamePlay Interfaces (Proc_GPI_*), 2026-11-15

The hourglass of the races, the nest and diamond counters and the compass of
the sky levels are GamePlay Interfaces: named 2D overlays owned by a level and
driven by its AI through procedures 349 to 357. Static trace (hype-decomp
`src/presentation/gameplay_interface.c`, `src/render/screen_animation.c`,
`src/render/screen_quad.c`, `src/ai/gameplay_interface_procedures.c`) and the
port. Tags: [read] read in the raw decompilation or the executable, [data]
read from the disc through the importer, [run] seen in the port, [open] not
established.

## Source

- Source file `X:\Cpa\tempgrp\GAM\mtl\playmo\P5\GamInter.c` (path string at
  005e9618). [read]
- Load (00446790): the shipped game reads the list head (first, last, count)
  from twelve bytes of the level GPT and a text handle from the level SDA
  (00446850). A script build would parse
  `<level>.gpi^GamePlayInterfaceList` instead; the disc has no such file. The
  handle gets the font `Playmo_Font2_0`. [read]
- Every level GPT has the triple at 0x3e18; the records are allocations in
  the level SNA. Eight levels have a list: brigand, brigand3, toras, toras2
  (`Sablier`, `CompteurNids`) and ciel1 to ciel4 (`Boussole` or
  `BoussoleAvecTour`, `CompteurGlobulus`). They are exactly the levels whose
  scripts call Proc_GPI. [data]

Records ([read] from the allocators, [data] sizes and chains checked by the
importer on all eight levels):

| Record | Size | Fields |
| --- | --- | --- |
| Interface | 0xf4 | name[200], +0xc8 drawn, +0xcc slide block, +0xd0 texture lists, +0xdc text items, +0xe8 next |
| Slide block | 0x18 | offset x y, target x y, milliseconds, +0x14 busy |
| Texture list | 0xe8 | name[200], +0xc8 shown, +0xcc current item, +0xd0 cells, +0xdc next |
| Texture item | 0xf0 | name[200], +0xc8 GLI material, rectangle (left top right bottom), UV window, +0xec angle |
| Text item | 0x11c | name[200], +0xc8 text[64], +0x108 centre x y, +0x110 next |

Names are found without regard to case, first match in list order (00445a00,
004457e0, 00445880, 00445830). The scripts spell them in lower case
(`compteurnids`), the records in mixed case (`CompteurNids`). [read][data]

## Drawing

- The frame function 00428200 draws, in order: the HUD, the interfaces
  (004469d0) and 0041e020, or the letterbox bars instead of all three in wide
  screen; then the dialogue, the fade, and last the running animations. [read]
- An interface is drawn while its `drawn` byte is set and its slide block, if
  any, is not busy. Each list draws its current item when the list's `shown`
  byte is set; then each text item is drawn. [read]
- An item is a quad (0047abb0) in 640x480 units with a UV window measured
  from the image's top-left (the draw passes 1 - v). With an angle other than
  zero the quad turns about its centre and is also mirrored top to bottom;
  with zero it is not. The compass script adds pi to its angle, which fits a
  designer correcting for that mirror. [read]
- All items use one material state: flags 0xfffffbf7 and texture flags 0x8,
  alpha blended, no colour key. `Pointer2` of the compass has a reversed
  window (1,1)-(0,0). [data]
- Text goes through FON_fn_vDrawText at `(x * 9 / W - 4.5, 3.375 - y * 9 / W)`
  centred on both axes, with W the device width; FON then projects with a
  half width of 4.65. At 640 pixels the nest counter's digits (centre 575)
  land near 567. [read] At other device widths the formula moves the text
  away from its panel; whether the original shows that is [open] (the port
  keeps the 640 layout).

## Procedures (handler 0053ef50)

| Id | Call | Behaviour |
| --- | --- | --- |
| 349 | SetDraw(interface, byte) | Stores `drawn`. A change swaps the slide block's offset and target. Hiding frees the interface's animations without toggling their flags. |
| 350 | SetImage(interface, list, item) | The list's current item; an unknown item leaves the list drawing nothing. |
| 351 | SetToNextImage | Next item of the list, wrapping. No site in the game. |
| 352 | FadeImage | Colour fade of a copied material. No site in the game. |
| 353 | MovingUV(interface, list, from, to, ms) | `to` becomes current, the list is hidden, and `from`'s texture is drawn with its window moving evenly to `to`'s. The rectangle follows the window through `from`'s pixels-per-UV scale, rounded to whole pixels, and the window is recomputed from the rounded rectangle. At the end the list is shown again. |
| 354 | Rotation(interface, list, item, real, ms) | Stores the item's angle. With a time, the whole texture turns in the list's place until then. |
| 355 | SetText | Unbounded copy into the 64-byte buffer. No site in the game. |
| 356 | SetTextNumber(interface, text, word) | `_itoa` of the raw operand word, base 10. |
| 357 | Slide(interface) | Ignored while busy. Every list's current item slides, as its whole texture, from rectangle + offset to rectangle + target in the block's time; the first toggles `drawn` and holds `busy` until it ends; offset and target swap. |

Quirks kept in the port: slides and rotations draw the whole texture, not the
item's window; the animated quads are drawn above the dialogue and the fade,
and also in wide screen, where the interfaces themselves are not; an
animation started with a time of zero is drawn once at its start values and
ends in the same frame (`CompteurGlobulus` slides in no time); cancelled
animations leave a list hidden or a slide busy. Animations advance by the
frame's milliseconds and freeze outside engine mode 9. [read]

Functions 216 (Func_GPI_DifferentFromCurrentImage, which returns 1 when the
names are equal) and 217 (Func_GPI_IsDrawn) have no site in the game.

## Sites (generation with this port)

113 sites in the eight levels: SetDraw 20, SetImage 25, MovingUV 10, Rotation
6, SetTextNumber 32, Slide 20. Who calls what:

- Race actors (brigand 1800, brigand3 310 and 1730, toras 2121, toras2 1739):
  before the start SetImage x2 and SetDraw 1; at the start SetImage
  (stream), MovingUV of both sand lists over the race time (`dsg_6`); at the
  end SetImage and SetDraw 0.
- Nest actors (1308 and its copies) and the level actor: SetTextNumber of
  `nids_actual`; the nest dummy (2058 and its copies) slides `compteurnids`
  in, waits and slides it out, at level start and after each nest.
- Hype in the sky levels (124): SetDraw `compteurglobulus` 1 and the two
  totals; the diamond icon (533): `glob_actual`.
- The compass dummy (1016, 1152, 1224, 1051): Slide, then Rotation with no
  time on every tick, from the facing angle to the target.
- Brigand 575 (Maliq's cutscene): SetDraw `compteurnids` 0.

## Port

- Model `model::gameplay_interface`, importer
  `openspace::level::gameplay_interface`, typed statement
  `Statement::GameplayInterface` (Rete schema 80).
- Each level with a list gets `levels/<level>/ui/gameplay_interfaces.tscn`: a
  Control per interface, a Control per list, a TextureRect per item (rectangle
  = offsets, window = AtlasTexture region and flips, angle = rotation with
  the mirror in `flip_v`), a Label per text in the level's dialogue font, and
  an `Animations` Control one z-index up. The level's own
  `ui/screen_<locale>.tscn` instances it after the HUD.
- `ui/gameplay_interfaces.gd` implements the calls and the animation step;
  compiled statements reach it through `source_gameplay_interfaces()`. A name
  the level lacks stops the Brain with a message (the source would crash).
- Checked: codec round trip; importer on all local levels; emitted calls;
  `godot/tests/gameplay_interface_probe.gd` (see docs/astrolabe/testing.md).

## Open

- Nothing was compared with the original. `brigand-race-chain.md` names
  frames 790 and 810 of a take that show the hourglass; the `~` glyph of the
  counters (drawn like a backslash here) and the text offset are the first
  things to compare.
- Timing uses Godot's frame delta in milliseconds, not the engine's integer
  frame time.
- Interface state is level state: it is not saved (the source keeps it in
  level memory only; a load re-reads the snapshot).
- A screen adopted by a parent screen hides its canvas, and its interfaces
  with it.
- FON_fn_vDraw3DString (005bb730) was read for the text placement and has no
  rewrite yet.
