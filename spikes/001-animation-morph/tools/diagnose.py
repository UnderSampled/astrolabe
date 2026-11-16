#!/usr/bin/env python3
"""Why does a frame-to-frame mesh change tween or stay stepped? (build side)

Reads the inventory (what every clip shows) and the correlation plan, and
accounts for EVERY adjacent mesh change the clips play (channel, frame f -> f+1,
slot a -> slot b, the loop wrap of a looping clip included) with its class and
what the tweened alternate does with it, in two columns:

  before   only frames of one exact group tweened (the first tween design)
  now      transition shapes: exact, uv_step and flip_step changes tween their
           points; UVs and quad diagonals step at the source frame

    diagnose.py <inventory.json> <correlation.json> [--rig KEY [--clip state_N]] [--out report.json]

With --clip every change of that clip is listed pair by pair.

For the changes that stay stepped it also says how far the part's points move
between the two frame meshes, relative to the part's size: that is all a tween
could have added there.
"""
import argparse
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import correlate  # noqa: E402

GATE_WORDS = {
    "w": "loop wrap of a state that does not loop to itself",
    "h": "next frame uses another hierarchy table",
    "c": "channel sits in another column of the next frame",
    "a": "channel has no object sample in the next frame",
    "k": "sample is not object kind",
    "m": "sample has no matrix",
    "s": "single-frame clip",
}
CLASS_WORDS = {
    "exact": "same points, triangles and UVs",
    "uv_step": "same points and triangles; corner UVs change at the frame",
    "flip_step": "same points; quad diagonals flip at the frame",
    "topology_other": "same point count, triangles differ beyond diagonal flips",
    "mirrored": "left/right mirror twin of the part (reversed winding)",
    "material_switch": "same geometry and UVs, another texture",
    "material_differs": "another texture and other UVs",
    "count_differs": "different point or triangle count",
    "no_shared_triangle": "same counts, no triangle in common",
    "permuted": "same mesh under another point numbering (reported only)",
    "placement_differs": "payloads place the two meshes differently",
    "ineligible": "no source model or sprite children",
    "empty": "one side has no mesh surface",
    "same_mesh": "two slots of the same mesh: nothing changes on screen",
}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("inventory")
    parser.add_argument("correlation")
    parser.add_argument("--rig")
    parser.add_argument("--clip")
    parser.add_argument("--out")
    args = parser.parse_args()
    inventory = json.load(open(args.inventory))
    plan = {r["key"]: r for r in json.load(open(args.correlation))["rigs"]}
    by_class = collections.Counter()
    now = collections.Counter()
    before = collections.Counter()
    reasons = collections.Counter()
    motion = collections.Counter()               # (reason, how far the points move)
    geometry = collections.Counter()             # material_differs: what the pair is otherwise
    lines = []
    for rig in inventory["rigs"]:
        if args.rig and rig["key"] != args.rig:
            continue
        rig_plan = plan[rig["key"]]
        exact_of = {}
        for group in rig_plan["groups"]:
            for channel in group["channels"]:
                for slot in group["base"]["slots"] + [s for shape in group["shapes"] for s in shape["slots"]]:
                    exact_of[(channel, slot)] = group["id"]
        tween_targets = {}
        for transition in rig_plan["transitions"]:
            targets = {slot for shape in transition["shapes"] for slot in shape["slots"]}
            for channel in transition["channels"]:
                for slot in transition["base"]["slots"]:
                    tween_targets[(channel, slot)] = targets
        for clip_name, clip in rig["clips"].items():
            if args.clip and clip_name != args.clip:
                continue
            gates = rig_plan["tween_gates"].get(clip_name, {})
            looped = clip["loop"] != 0
            for channel, runs in sorted(clip["channels"].items(), key=lambda item: int(item[0])):
                sequence = correlate.expand(runs)
                count = len(sequence)
                for frame in range(count):
                    if frame + 1 == count and not looped:
                        continue
                    nxt = (frame + 1) % count
                    a, b = sequence[frame], sequence[nxt]
                    if a == b or a < 0 or b < 0:
                        continue
                    kind = rig_plan["pair_classes"].get(f"{a}>{b}", "unknown")
                    code = gates.get(channel, "a" * count)[frame] if frame < len(gates.get(channel, "")) else "a"
                    admitted = code == "1"
                    by_class[kind] += 1
                    was = admitted and exact_of.get((channel, str(a))) is not None and exact_of.get((channel, str(a))) == exact_of.get((channel, str(b)))
                    tweens = admitted and str(b) in tween_targets.get((channel, str(a)), ())
                    before[(kind, was)] += 1
                    now[(kind, tweens)] += 1
                    moved, size, geometry_relation = (rig_plan.get("pair_motion", {}).get(f"{a}>{b}") or [None, None, None])
                    share = None if moved is None else moved / max(size or 0.0, 1e-9)
                    if moved is None:
                        moves = "point or triangle counts differ"
                    elif moved <= 1e-6 or share <= 1e-5:     # 32-bit float noise
                        moves = "points do not move"
                    else:
                        moves = "points move <= 5% of the part size" if share <= 0.05 else "points move > 5% of the part size"
                    if tweens:
                        how = "TWEENED points" + {"exact": "", "uv_step": "; UVs step at the frame", "flip_step": "; diagonals flip at the frame"}[kind]
                    elif kind in correlate.TWEEN_CLASSES:
                        how = "stepped: " + GATE_WORDS.get(code, code)
                        reasons[GATE_WORDS.get(code, code)] += 1
                        motion[(GATE_WORDS.get(code, code), moves)] += 1
                    else:
                        how = "stepped: " + CLASS_WORDS.get(kind, kind)
                        reasons[CLASS_WORDS.get(kind, kind)] += 1
                        if kind not in ("empty", "same_mesh"):
                            motion[(CLASS_WORDS.get(kind, kind), moves)] += 1
                        if kind == "material_differs":
                            geometry[{"uv_animated": "same points and triangles, other UVs", "retriangulated": "triangles differ too",
                                      "mirrored": "mirror twin"}.get(geometry_relation, str(geometry_relation))] += 1
                        if moves.startswith("points move"):
                            how += f" (points move {100.0 * share:.1f}% of the part size)"
                    if args.clip:
                        detail = rig_plan.get("pair_details", {}).get(f"{a}>{b}", "")
                        lines.append(f"channel {channel:>4} frame {frame:>3}->{nxt:<3} slot {a:>3}->{b:<3} {kind:<17} {'(was tweened)' if was else '(was stepped)'} now {how}  {detail[:70]}")
    total = sum(by_class.values())
    report = {
        "scope": {"rig": args.rig, "clip": args.clip, "levels": inventory["levels"]},
        "mesh_changes": total,
        "by_class": dict(by_class),
        "tweened_before": sum(v for (k, t), v in before.items() if t),
        "tweened_now": sum(v for (k, t), v in now.items() if t),
        "tweened_now_by_class": {k: v for (k, t), v in now.items() if t},
        "stepped_now_by_reason": dict(reasons),
        "stepped_point_motion": {f"{reason}|{moves}": count for (reason, moves), count in sorted(motion.items())},
        "material_differs_geometry": dict(geometry),
    }
    if args.out:
        json.dump(report, open(args.out, "w"), indent=1)
    for line in lines:
        print(line)
    print(f"mesh changes: {total}   tweened before: {report['tweened_before']} ({100.0 * report['tweened_before'] / max(total, 1):.1f}%)   tweened now: {report['tweened_now']} ({100.0 * report['tweened_now'] / max(total, 1):.1f}%)")
    print(f"  {'class':<18} {'changes':>8} {'share':>6} {'before':>8} {'now':>8}")
    for kind, count in by_class.most_common():
        print(f"  {kind:<18} {count:>8} {100.0 * count / max(total, 1):5.1f}% {before.get((kind, True), 0):>8} {now.get((kind, True), 0):>8}")
    print("  still stepped, by reason:")
    for reason, count in reasons.most_common():
        print(f"    {count:>7}  {reason}")
        for (motion_reason, moves), part in sorted(motion.items(), key=lambda item: -item[1]):
            if motion_reason == reason:
                print(f"             {part:>7}  {moves}")
    if geometry:
        print("  'another texture and other UVs' pairs, otherwise: " + ", ".join(f"{count} {what}" for what, count in geometry.most_common()))


if __name__ == "__main__":
    main()
