#!/usr/bin/env python3
"""Focused regression for the reported stutter as Hype stands back up
(state_361 frames 100..130: landing at 102, rising through 128).

Reads traces written by godot/trace.gd (`run.sh stutter`) and checks three
separate causes, each on what is actually drawn or aimed at:

  camera       the --follow aim must not snap at source-frame boundaries
               (it used to aim at a mesh's own AABB, which jumps whenever
               another transition mesh is shown)
  rigid        a channel's basis columns must not shrink between two source
               frames (the component-wise blend of composed matrices did, by
               up to cos(angle / 2) for a large turn)
  composition  the in-between drawn shape of a morphing part may deform no
               more than its local morph alone (the part transform must not
               add distortion), and no vertex may move backwards along its
               path (no double motion)

    stutter_check.py <trace.json> [--expect-fail camera,rigid,composition]

Exit 0 when every check passes, or when exactly the --expect-fail checks
fail (to show a red baseline, e.g. the earlier library).
"""
import json
import math
import random
import sys

WINDOW = (100, 129)
CAMERA_SNAP = 3.0          # a boundary step may be at most this many in-frame steps
CAMERA_SLACK = 0.004       # ... plus this many metres
RIGID_RATIO = 0.985        # mid-interval column length / blend of the source lengths
COMPOSITION_SLACK = 0.01   # drawn distortion vs local-morph distortion
BACKTRACK = 0.002          # metres a vertex may step back along its chord


def columns(transform):
    return [transform[0:3], transform[3:6], transform[6:9]]


def apply(transform, point):
    x, y, z = columns(transform)
    origin = transform[9:12]
    return [x[i] * point[0] + y[i] * point[1] + z[i] * point[2] + origin[i] for i in range(3)]


def inverse(transform):
    x, y, z = columns(transform)
    m = [[x[0], y[0], z[0]], [x[1], y[1], z[1]], [x[2], y[2], z[2]]]
    a, b, c = m[0]
    d, e, f = m[1]
    g, h, i = m[2]
    det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
    inv = [[(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det],
           [(f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det],
           [(d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]]
    origin = transform[9:12]
    shift = [-sum(inv[r][k] * origin[k] for k in range(3)) for r in range(3)]
    return [inv[0][0], inv[1][0], inv[2][0], inv[0][1], inv[1][1], inv[2][1], inv[0][2], inv[1][2], inv[2][2]] + shift


def vertices(record, channel):
    flat = record.get("vertices_" + channel)
    return None if flat is None else [flat[i:i + 3] for i in range(0, len(flat), 3)]


def main():
    path = sys.argv[1]
    expect_fail = set()
    if "--expect-fail" in sys.argv:
        expect_fail = set(sys.argv[sys.argv.index("--expect-fail") + 1].split(","))
    trace = json.load(open(path))
    steps = trace["substeps"]
    samples = trace["samples"]
    first = samples[0]["frame"]

    def at(frame, step):
        return samples[(frame - first) * steps + step]

    frames = [f for f in range(*WINDOW) if f >= first and (f + 1 - first) * steps < len(samples)]
    result = {}

    # Camera: boundary step vs steps inside the frame, for the aim render.gd uses
    # and, for comparison, the mesh-AABB aim it used before.
    for aim in ("follow_center", "follow_center_mesh_aabb"):
        worst = (0.0, None)
        for frame in frames:
            inside = max(math.dist(at(frame, k)[aim], at(frame, k + 1)[aim]) for k in range(steps - 1))
            boundary = math.dist(at(frame, steps - 1)[aim], at(frame + 1, 0)[aim])
            excess = boundary - (CAMERA_SNAP * inside + CAMERA_SLACK)
            if excess > worst[0]:
                worst = (excess, frame)
        result[aim] = {"worst_snap_excess_m": round(worst[0], 4), "frame": worst[1]}
    camera_ok = result["follow_center"]["worst_snap_excess_m"] == 0.0

    # Rigid: every channel's basis column at mid-interval vs the source lengths.
    worst = (1.0, None, None)
    for frame in frames:
        a, mid, b = at(frame, 0)["channels"], at(frame, steps // 2)["channels"], at(frame + 1, 0)["channels"]
        for channel in mid:
            if channel not in a or channel not in b or int(channel) >= 100:
                continue  # effect sprites (channels >= 100) are not body parts
            for k in range(3):
                want = 0.5 * (a[channel]["scale"][k] + b[channel]["scale"][k])
                ratio = mid[channel]["scale"][k] / want
                if ratio < worst[0]:
                    worst = (ratio, frame, channel)
    result["rigid"] = {"worst_column_ratio": round(worst[0], 4), "frame": worst[1], "channel": worst[2]}
    rigid_ok = worst[0] >= RIGID_RATIO

    # Composition: drawn distortion vs the local morph's own, and backtracking.
    rng = random.Random(1)
    worst_extra, worst_back, where = 0.0, 0.0, None
    checked = 0
    for channel in sorted({k[len("vertices_"):] for k in samples[0] if k.startswith("vertices_")}, key=int):
        for frame in frames:
            span = [at(frame, k) for k in range(steps)]
            drawn = [vertices(r, channel) for r in span]
            if any(d is None or len(d) != len(drawn[0]) for d in drawn):
                continue
            if span[0]["channels"][channel]["nodes"] != span[-1]["channels"][channel]["nodes"]:
                continue  # the shown mesh steps inside the window: nothing in between to judge
            local = [[apply(inverse(r["channels"][channel]["transform"]), p) for p in d] for r, d in zip(span, drawn)]
            count = len(drawn[0])
            pairs = [(rng.randrange(count), rng.randrange(count)) for _ in range(300)]
            end = steps - 1

            def distortion(points):
                low = 1.0
                for i, j in pairs:
                    d0, d1 = math.dist(points[0][i], points[0][j]), math.dist(points[end][i], points[end][j])
                    if min(d0, d1) < 0.05:
                        continue
                    for k in range(1, end):
                        low = min(low, math.dist(points[k][i], points[k][j]) / (d0 + (d1 - d0) * k / end))
                return low

            extra = distortion(local) - distortion(drawn)
            back = 0.0
            for v in range(count):
                start, stop = drawn[0][v], drawn[end][v]
                chord = math.dist(start, stop)
                if chord < 0.02:
                    continue
                direction = [(stop[i] - start[i]) / chord for i in range(3)]
                along = [sum((drawn[k][v][i] - start[i]) * direction[i] for i in range(3)) for k in range(end + 1)]
                back = max(back, max(along[k] - along[k + 1] for k in range(end)))
            checked += 1
            if extra > worst_extra:
                worst_extra, where = extra, (frame, channel)
            worst_back = max(worst_back, back)
    result["composition"] = {"intervals": checked, "worst_extra_distortion": round(worst_extra, 4), "at": where,
                             "worst_backtrack_m": round(worst_back, 4)}
    composition_ok = checked > 0 and worst_extra <= COMPOSITION_SLACK and worst_back <= BACKTRACK

    outcome = {"camera": camera_ok, "rigid": rigid_ok, "composition": composition_ok}
    failed = {name for name, ok in outcome.items() if not ok}
    print(json.dumps({"trace": path, "mode": trace["mode"], "clip": trace["clip"], "frames": [frames[0], frames[-1]],
                      "passed": sorted(set(outcome) - failed), "failed": sorted(failed), **result}))
    return 0 if failed == expect_fail else 1


if __name__ == "__main__":
    sys.exit(main())
