#!/usr/bin/env python3
"""Correlate original frame meshes by ORIGINAL point/UV indices (build side).

Inputs
  * `inventory.json` from `godot/scan.gd`: which accepted Godot frame mesh each
    rig channel shows at each source frame.
  * A Rete package per level, written by the accepted converter binary
    (`astrolabe import-openspace`). Rete keeps each frame model's original point
    list, triangle point indices, UV list and UV indices. The converted Godot
    meshes are unrolled corner lists and no longer carry those indices, so the
    identity proof has to come from here.

Texture identity plus vertex count only nominates a pair of frame meshes. A
pair a -> b is then classified, per source element, under original point-index
identity (see `classify_pair`):

  exact            same material, same oriented triangles (order and rotation
                   may differ), every (triangle, point) corner has the same UV
  uv_step          same oriented triangles; some corner UV VALUES differ
  flip_step        every differing triangle belongs to a pair that
                   re-triangulates the same quad along its other diagonal
  ...and the classes that are never morphed: topology_other, mirrored,
  material_switch, material_differs, count_differs, no_shared_triangle,
  placement_differs, ineligible, empty.

Two native representations follow from that:

  exact groups      (stepped `morph` library) meshes that are mutually `exact`
                    become ONE ArrayMesh with a blend shape per further frame.
                    A blend shape carries position/normal only and shares
                    topology, UVs, colours and material with its base, so only
                    `exact` frames can be shapes of one mesh without change.
  transition shapes (opt-in `smooth` library) every frame mesh a that some clip
                    follows with a compatible b (exact, uv_step, flip_step)
                    becomes its own ArrayMesh: a's stored surface plus a shape
                    `to_<b>` holding b's POINT positions and normals in a's
                    corner order. During the interval the points move; at the
                    next source frame mesh b itself takes over, so UVs and quad
                    diagonals change exactly when the original changes them and
                    every source frame is the unmodified frame mesh.

Output: `correlation.json` (build-side report and conversion plan).
"""
import argparse
import collections
import hashlib
import json
import math
import os
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import msgpack_lite  # noqa: E402

CORNER_ORDER = (0, 2, 1)  # src/godot/resources.rs writes each source triangle's corners in this order.


def f32(value):
    return struct.unpack("<f", struct.pack("<f", value))[0]


class Models:
    def __init__(self, rete_roots):
        self.rete_roots = rete_roots
        self.cache = {}
        self.materials = {}

    def rete_path(self, mesh_path):
        # res://generated/hype/shared/<id>.mesh.tres            -> fix:/<id>
        # res://generated/hype/levels/<level>/<id>.mesh.tres    -> level:/<id>
        relative = mesh_path.split("res://generated/hype/", 1)[1]
        assert relative.endswith(".mesh.tres"), mesh_path
        relative = relative[: -len(".mesh.tres")]
        if relative.startswith("shared/"):
            level = None
            asset = "fix/" + relative[len("shared/"):]
        else:
            _, level, rest = relative.split("/", 2)
            asset = f"levels/{level}/{rest}"
        for root_level, root in self.rete_roots.items():
            if level is not None and level != root_level:
                continue
            candidate = os.path.join(root, asset + ".rete")
            if os.path.exists(candidate):
                return candidate
        return None

    def load(self, mesh_path):
        if mesh_path in self.cache:
            return self.cache[mesh_path]
        path = self.rete_path(mesh_path)
        model = None
        if path is not None:
            document = msgpack_lite.unpack(open(path, "rb").read())
            if document.get("kind") == "model":
                model = document["value"]
            elif document.get("kind") == "model-instance":
                model = None  # per-instance prelit variants are not correlated in this spike
        self.cache[mesh_path] = model
        return model

    def asset(self, reference):
        """Any Rete asset value by its role URI (fix:/... or level:/...)."""
        if ":/" not in reference:
            return None
        role, rest = reference.split(":/", 1)
        for level, root in self.rete_roots.items():
            path = os.path.join(root, "fix" if role == "fix" else f"levels/{level}", rest + ".rete")
            if os.path.exists(path):
                return msgpack_lite.unpack(open(path, "rb").read())["value"]
        return None

    def texture(self, material_ref, any_root):
        if material_ref in self.materials:
            return self.materials[material_ref]
        role, rest = material_ref.split(":/", 1)
        info = None
        for level, root in self.rete_roots.items():
            base = os.path.join(root, "fix" if role == "fix" else f"levels/{level}", rest + ".rete")
            if os.path.exists(base):
                visual = msgpack_lite.unpack(open(base, "rb").read())["value"].get("visual")
                if visual:
                    size = (visual.get("texture_info") or {}).get("logical_size")
                    info = {"texture": visual.get("texture"), "size": size}
                break
        self.materials[material_ref] = info
        return info


def part_size(model):
    """Bounding-box diagonal of a frame model's points (model units)."""
    points = model["positions"]
    if not points:
        return 0.0
    low = [min(p[c] for p in points) for c in range(3)]
    high = [max(p[c] for p in points) for c in range(3)]
    return math.dist(low, high)


def canonical(triangle):
    k = triangle.index(min(triangle))
    return (triangle[k], triangle[(k + 1) % 3], triangle[(k + 2) % 3])


def describe(model):
    """Index-level description of one frame model, in Godot surface order."""
    surfaces = []
    for submesh_index, sub in enumerate(model["submeshes"]):
        if not sub["triangles"]:
            continue  # the converter writes no surface for an empty element
        corners = {}
        occurrence = collections.Counter()
        order = []
        for face, (triangle, uv_index) in enumerate(zip(sub["triangles"], sub["uv_indices"])):
            key = canonical(triangle)
            ordinal = occurrence[key]
            occurrence[key] += 1
            order.append((key, ordinal))
            for slot, source_corner in enumerate(CORNER_ORDER):
                point = triangle[source_corner]
                u, v = sub["texcoords"][uv_index[source_corner]]
                corners[(key, ordinal, point)] = (3 * face + slot, (f32(u), f32(1.0 - f32(v))))
        surfaces.append({
            "name": f"surface_{submesh_index}",
            "source_index": sub.get("source_index"),
            "material": sub["material"],
            "triangles": order,
            "corners": corners,
            "vertex_count": 3 * len(sub["triangles"]),
        })
    return {
        "points": len(model["positions"]),
        "point_normals": len(model["normals"]) == len(model["positions"]) and len(model["positions"]) > 0,
        "surfaces": surfaces,
    }


def structure_key(d, with_material=True):
    return (
        d["points"],
        d["point_normals"],
        tuple((s["name"], s["material"] if with_material else None, len(s["triangles"])) for s in d["surfaces"]),
    )


def exact_signature(d):
    digest = hashlib.sha256()
    digest.update(repr(structure_key(d)).encode())
    for s in d["surfaces"]:
        for key in sorted(s["corners"]):
            digest.update(repr((key, s["corners"][key][1])).encode())
    return digest.hexdigest()[:20]


def relate(base, base_model, other, other_model, models):
    """Relation of `other` to `base` under original point-index identity."""
    result = {"relation": None, "reasons": []}
    if base["points"] != other["points"]:
        result["relation"] = "unrelated"
        result["reasons"].append(f"point count {other['points']} != {base['points']}")
        return result
    if [s["name"] for s in base["surfaces"]] != [s["name"] for s in other["surfaces"]]:
        result["relation"] = "unrelated"
        result["reasons"].append("source element list differs")
        return result
    if base["point_normals"] != other["point_normals"]:
        result["relation"] = "unrelated"
        result["reasons"].append("normal channel presence differs")
        return result
    material_differs = False
    shared = total = 0
    reversed_shared = 0
    uv_max = 0.0
    uv_max_texels = 0.0
    uv_differing = 0
    corners_compared = 0
    moved = 0.0
    for p, q in zip(base_model["positions"], other_model["positions"]):
        moved = max(moved, math.dist(p, q))
    skew = 0.0
    for a, b in zip(base["surfaces"], other["surfaces"]):
        if len(a["triangles"]) != len(b["triangles"]):
            result["relation"] = "unrelated"
            result["reasons"].append(f"{a['name']}: triangle count {len(b['triangles'])} != {len(a['triangles'])}")
            return result
        if a["material"] != b["material"]:
            material_differs = True
        set_a = collections.Counter(a["triangles"])
        set_b = collections.Counter(b["triangles"])
        total += len(a["triangles"])
        common = set_a & set_b
        shared += sum(common.values())
        flipped = collections.Counter((k[0], k[2], k[1]) for k, _ in b["triangles"])
        flipped_canonical = collections.Counter(canonical(list(k)) for k in flipped.elements())
        reversed_shared += sum((collections.Counter(k for k, _ in a["triangles"]) & flipped_canonical).values())
        texture = models.texture(a["material"], None) or {}
        size = texture.get("size") or [1, 1]
        for key, (_, uv) in a["corners"].items():
            if key in b["corners"]:
                corners_compared += 1
                other_uv = b["corners"][key][1]
                if uv != other_uv:
                    uv_differing += 1
                    uv_max = max(uv_max, abs(uv[0] - other_uv[0]), abs(uv[1] - other_uv[1]))
                    uv_max_texels = max(
                        uv_max_texels,
                        abs(uv[0] - other_uv[0]) * size[0],
                        abs(uv[1] - other_uv[1]) * size[1],
                    )
        # A flipped quad diagonal: the frame's own surface differs from the base
        # triangulation by at most the distance between the diagonals' midpoints.
        missing = [k for k, _ in a["triangles"] if (k, 0) not in set_b]
        for i, first in enumerate(missing):
            for second in missing[i + 1:]:
                quad = set(first) | set(second)
                edge = set(first) & set(second)
                if len(quad) == 4 and len(edge) == 2:
                    others = list(quad - edge)
                    positions = other_model["positions"]
                    mid_a = [(positions[list(edge)[0]][c] + positions[list(edge)[1]][c]) / 2 for c in range(3)]
                    mid_b = [(positions[others[0]][c] + positions[others[1]][c]) / 2 for c in range(3)]
                    skew = max(skew, math.dist(mid_a, mid_b))
    result.update({
        "triangles": total,
        "shared_triangles": shared,
        "reversed_shared_triangles": reversed_shared,
        "uv_differing_corners": uv_differing,
        "uv_compared_corners": corners_compared,
        "uv_max_delta": uv_max,
        "uv_max_texels": uv_max_texels,
        "max_point_motion": moved,
        "retriangulation_skew": skew,
        "material_differs": material_differs,
    })
    if shared == total:
        if uv_differing == 0:
            result["relation"] = "material_switch" if material_differs else "exact"
        else:
            result["relation"] = "uv_animated"
            result["reasons"].append(f"{uv_differing} corner UVs differ, max {uv_max:.4f} ({uv_max_texels:.1f} texels)")
    elif reversed_shared == total and shared == 0:
        result["relation"] = "mirrored"
        result["reasons"].append("all triangles have reversed winding")
    elif shared > 0:
        result["relation"] = "retriangulated"
        result["reasons"].append(f"{total - shared} of {total} triangles differ")
        if uv_differing:
            result["reasons"].append(f"{uv_differing} corner UVs differ, max {uv_max:.4f} ({uv_max_texels:.1f} texels)")
    else:
        result["relation"] = "unrelated"
        result["reasons"].append("no shared oriented triangle under index identity")
    # What the pair is with the material difference set aside (report only).
    result["geometry_relation"] = "exact" if result["relation"] == "material_switch" else result["relation"]
    if material_differs and result["relation"] not in ("material_switch", "unrelated"):
        result["reasons"].append("material differs")
        result["relation"] = "material_differs"
    return result


def flips_only(a, b):
    """Are all triangle differences between two same-point descriptions quad
    diagonal flips? Two triangles of `a` that share an edge p-q (in opposite
    directions) and whose other corners are r and s must be replaced in `b` by
    the two triangles of the same oriented quad that share r-s instead.
    Returns (ok, flipped quad count, leftover triangle count)."""
    quads = 0
    leftover = 0
    for sa, sb in zip(a["surfaces"], b["surfaces"]):
        set_a = collections.Counter(k for k, _ in sa["triangles"])
        set_b = collections.Counter(k for k, _ in sb["triangles"])
        only_a = list((set_a - set_b).elements())
        only_b = collections.Counter((set_b - set_a).elements())
        used = [False] * len(only_a)
        for i, first in enumerate(only_a):
            if used[i]:
                continue
            for j in range(i + 1, len(only_a)):
                if used[j]:
                    continue
                second = only_a[j]
                shared = set(first) & set(second)
                if len(shared) != 2 or len(set(first) | set(second)) != 4:
                    continue
                p = q = None
                for k in range(3):
                    u, v = first[k], first[(k + 1) % 3]
                    if u in shared and v in shared:
                        p, q = u, v
                if p is None or not any(second[k] == q and second[(k + 1) % 3] == p for k in range(3)):
                    continue  # not one consistently oriented quad
                r = next(x for x in first if x not in shared)
                s = next(x for x in second if x not in shared)
                want = [canonical([r, p, s]), canonical([s, q, r])]
                if want[0] != want[1] and all(only_b[w] > 0 for w in want):
                    for w in want:
                        only_b[w] -= 1
                    used[i] = used[j] = True
                    quads += 1
                    break
        leftover += used.count(False) + sum(only_b.values())
    return leftover == 0 and quads > 0, quads, leftover


def uv_permutation(a_model, b_model):
    """A point bijection induced by matching triangles on their exact corner UV
    triples, when every triangle's UV triple is unique in its element. Used only
    to REPORT whether a pair with no shared triangle is the same mesh with
    another point numbering. Returns the point map or None."""
    mapping = {}
    if len(a_model["submeshes"]) != len(b_model["submeshes"]):
        return None
    for ma, mb in zip(a_model["submeshes"], b_model["submeshes"]):
        def keyed(sub):
            table = {}
            for triangle, uvs in zip(sub["triangles"], sub["uv_indices"]):
                corners = [(triangle[c], tuple(f32(x) for x in sub["texcoords"][uvs[c]])) for c in range(3)]
                k = min(range(3), key=lambda i: (corners[i][1], corners[(i + 1) % 3][1], corners[(i + 2) % 3][1]))
                ordered = corners[k:] + corners[:k]
                key = tuple(c[1] for c in ordered)
                if key in table:
                    return None  # two triangles with the same UV triple: ambiguous
                table[key] = [c[0] for c in ordered]
            return table
        ta, tb = keyed(ma), keyed(mb)
        if ta is None or tb is None or set(ta) != set(tb):
            return None
        for key, points in ta.items():
            for pa, pb in zip(points, tb[key]):
                if mapping.setdefault(pa, pb) != pb:
                    return None
    if len(set(mapping.values())) != len(mapping):
        return None
    return mapping


TWEEN_CLASSES = ("exact", "uv_step", "flip_step")


def classify_pair(a, a_model, b, b_model, models, try_mirror=True):
    """Class of the frame-mesh pair a -> b and the facts behind it."""
    relation = relate(a, a_model, b, b_model, models)
    kind = relation["relation"]
    facts = {
        "detail": "; ".join(relation["reasons"]),
        "max_point_motion": relation.get("max_point_motion", 0.0),
        "uv_differing_corners": relation.get("uv_differing_corners", 0),
        "uv_max_texels": relation.get("uv_max_texels", 0.0),
        "flipped_quads": 0,
        # Report only: how far the points move (None when the counts differ) and
        # the part's size, so a stepped change can say what a tween would have moved.
        "point_motion": relation.get("max_point_motion"),
        "part_size": part_size(a_model),
        "geometry_relation": relation.get("geometry_relation"),
    }
    if kind == "exact":
        return "exact", facts
    if kind == "uv_animated":
        return "uv_step", facts
    if kind == "retriangulated":
        ok, quads, leftover = flips_only(a, b)
        facts["flipped_quads"] = quads
        facts["detail"] = f"{quads} quad diagonals flipped, {leftover} other triangles differ; " + facts["detail"]
        if not ok:
            return "topology_other", facts
        if not a["point_normals"]:
            # A flipped triangle has no frame-b face normal in a's corner order.
            facts["detail"] += "; no per-point normals"
            return "topology_other", facts
        return "flip_step", facts
    if kind in ("mirrored", "material_switch", "material_differs"):
        return kind, facts
    same_counts = (
        a["points"] == b["points"] and a["point_normals"] == b["point_normals"]
        and [(s["name"], len(s["triangles"])) for s in a["surfaces"]] == [(s["name"], len(s["triangles"])) for s in b["surfaces"]]
    )
    if not same_counts:
        return "count_differs", facts
    if [s["material"] for s in a["surfaces"]] != [s["material"] for s in b["surfaces"]]:
        return "material_differs", facts
    if try_mirror:
        # The left/right twin of a part: the same points and triangles with the
        # winding reversed (possibly with a diagonal flip as well). Moving its
        # points to the twin would fold the part through a plane; never morphed.
        twin = dict(b_model, submeshes=[
            dict(sub, triangles=[[t[0], t[2], t[1]] for t in sub["triangles"]], uv_indices=[[u[0], u[2], u[1]] for u in sub["uv_indices"]])
            for sub in b_model["submeshes"]
        ])
        kind, _ = classify_pair(a, a_model, describe(twin), twin, models, try_mirror=False)
        if kind in TWEEN_CLASSES:
            facts["detail"] = f"mirror image of the same part (reversed winding; {kind} after reversing)"
            return "mirrored", facts
    if uv_permutation(a_model, b_model) is not None:
        return "permuted", facts
    return "no_shared_triangle", facts


def corner_map(base, other, base_model, other_model):
    """For every base Godot corner: the frame's Godot corner holding the same
    original point. Exact frames map the same (triangle, point) corner; a
    retriangulated frame falls back to any corner of that point in the element."""
    maps = []
    for a, b in zip(base["surfaces"], other["surfaces"]):
        by_point = {}
        for (key, ordinal, point), (corner, _) in sorted(b["corners"].items(), key=lambda item: item[1][0]):
            by_point.setdefault(point, corner)
        mapping = [None] * a["vertex_count"]
        same_corner = 0
        for (key, ordinal, point), (corner, _) in a["corners"].items():
            hit = b["corners"].get((key, ordinal, point))
            if hit is not None:
                mapping[corner] = hit[0]
                same_corner += 1
            elif point in by_point:
                mapping[corner] = by_point[point]
        if any(value is None for value in mapping):
            return None
        maps.append({"surface": a["name"], "corners": mapping, "same_corner": same_corner})
    return maps


def tween_gates(models, clip_name, clip, policy="source"):
    """Per channel, which frame intervals may tween the channel's transform.

    One character per frame f for the interval f -> f+1 (the last one is the
    wrap to frame 0): "1" admitted, otherwise the reason it is held:
      s  the clip has a single frame
      w  wrap of a state whose next state is not itself
      h  the next frame uses another hierarchy table        (policy "source" only)
      c  the next frame's same column holds another channel (policy "source" only)
      a  the channel has no object sample in the next frame
      k  the sample is not object kind in both frames
      m  one of the two samples has no matrix
    Returns None when the source clip is unavailable.

    policy "source" is the ORIGINAL engine's (dormant) interpolation admission,
    read statically from GAM_PlayAnim: 00436810 admits an interval only when the
    next frame uses the same hierarchy table, and at the last frame only when
    the state's next state is itself; 00436990 pairs the current sample with the
    next frame's sample in the SAME column and requires the same channel and
    kind; 004330f0 interpolates object-kind samples only; 004369e0 returns the
    current or next matrix unchanged when either sample has no matrix.
    Hierarchy tables are compared by value here (the engine compares pointers).

    policy "part" drops h and c. Those two conditions protect an interpolation
    of LOCAL sample matrices before the hierarchy is composed. The port keys
    each logical channel's transform already composed to the actor root, so two
    consecutive frames of one logical channel are two poses in one space
    whatever the hierarchy table or the column order did. It still requires the
    same logical channel to be an object sample with a matrix in both frames
    and keeps the self-loop rule for the wrap. It is a presentation choice of
    the port, not something the original engine is shown to do.
    """
    animation = models.asset(clip.get("source_animation") or "")
    if animation is None or len(animation["frames"]) != clip["frames"]:
        return None
    frames = animation["frames"]
    samples = animation["samples"]
    count = len(frames)
    state = int(clip_name.rsplit("_", 1)[1])
    self_loop = clip.get("source_state_next", -1) == state

    def keyed(frame):
        out = {}
        occurrences = collections.Counter()
        for column, sample_index in enumerate(frame["samples"]):
            sample = samples[sample_index]
            channel = sample["channel"]
            if channel is None:
                continue
            out[str(channel + 256 * occurrences[channel])] = (column, sample)
            occurrences[channel] += 1
        return out

    per_frame = [keyed(frame) for frame in frames]
    gates = {}
    for index, frame in enumerate(frames):
        target = (index + 1) % count
        wrap = index + 1 == count
        nxt = frames[target]
        for key, (column, sample) in per_frame[index].items():
            if count <= 1:
                code = "s"
            elif wrap and not self_loop:
                code = "w"
            elif policy == "source" and frame["hierarchy"] != nxt["hierarchy"]:
                code = "h"
            else:
                if policy == "source":
                    other = samples[nxt["samples"][column]] if column < len(nxt["samples"]) else None
                    if other is not None and other["channel"] != sample["channel"]:
                        other = None
                    missing = "c"
                else:
                    other = per_frame[target].get(key, (None, None))[1]
                    missing = "a"
                if other is None:
                    code = missing
                elif sample["kind"] != "Object" or other["kind"] != "Object":
                    code = "k"
                elif sample["transform"] is None or other["transform"] is None:
                    code = "m"
                else:
                    code = "1"
            flags = gates.setdefault(key, ["a"] * count)
            flags[index] = code
    return {key: "".join(flags) for key, flags in gates.items()}


def tween_parents(models, clip):
    """Per channel, the logical channel its source sample is parented to in
    each frame ("" at the root), keyed like tween_gates, as [value, count] runs.

    The converter composes each frame's local samples through that frame's
    hierarchy table (src/godot/animation.rs `bake`): a [child column, parent
    column] couple whose parent sample has no logical channel is ignored. The
    opt-in tween interpolates a channel's pose relative to this parent, as the
    original's dormant interpolator does before the hierarchy is composed.
    """
    animation = models.asset(clip.get("source_animation") or "")
    if animation is None or len(animation["frames"]) != clip["frames"]:
        return None
    samples = animation["samples"]
    per_channel = {}
    count = len(animation["frames"])
    for index, frame in enumerate(animation["frames"]):
        keys = []
        occurrences = collections.Counter()
        for sample_index in frame["samples"]:
            channel = samples[sample_index]["channel"]
            if channel is None:
                keys.append(None)
                continue
            keys.append(str(channel + 256 * occurrences[channel]))
            occurrences[channel] += 1
        parents = [None] * len(keys)
        for child, parent in frame["hierarchy"]:
            if keys[parent] is not None:
                parents[child] = keys[parent]
        for column, key in enumerate(keys):
            if key is None:
                continue
            per_channel.setdefault(key, [""] * count)[index] = parents[column] or ""
    out = {}
    for key, values in per_channel.items():
        runs = []
        for value in values:
            if runs and runs[-1][0] == value:
                runs[-1][1] += 1
            else:
                runs.append([value, 1])
        out[key] = runs
    return out


def expand(runs):
    out = []
    for value, count in runs:
        out.extend([value] * count)
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("inventory")
    parser.add_argument("output")
    parser.add_argument("--rete", action="append", required=True, help="level=path")
    parser.add_argument("--drop-slot", action="append", default=[], help="family:slot excluded from groups and transitions (override-invalidation demo)")
    parser.add_argument("--transform-policy", choices=["source", "part"], default="source",
                        help="which intervals may tween a channel transform (see tween_gates)")
    args = parser.parse_args()
    started = time.time()
    inventory = json.load(open(args.inventory))
    models = Models(dict(item.split("=", 1) for item in args.rete))
    payloads = inventory["payloads"]
    dropped = set(args.drop_slot)

    described = {}

    def description(mesh):
        if mesh not in described:
            model = models.load(mesh)
            described[mesh] = (describe(model), model) if model is not None else None
        return described[mesh]

    totals = collections.Counter()
    change_classes = collections.Counter()      # every adjacent mesh change the clips play, by class
    change_handling = collections.Counter()     # (class, tweened|stepped reason)
    distinct_pairs = collections.Counter()      # distinct (rig, mesh a, mesh b) by class
    gate_codes = collections.Counter()
    rigs_out = []
    for rig in inventory["rigs"]:
        # Slot -> payload is one assignment per rig (the selected configuration).
        slot_payload = {}
        for channel, slots in rig["channels"].items():
            for slot, payload_path in slots.items():
                assert slot_payload.setdefault(slot, payload_path) == payload_path, "slot payload differs between channels"
        slot_mesh = {}
        no_surface = 0
        for slot, payload_path in slot_payload.items():
            visual = payloads[payload_path]["visual"]
            if visual is None or not visual["mesh"] or not visual["surfaces"]:
                no_surface += 1
                continue
            slot_mesh[slot] = visual["mesh"]

        def local_of(slot):
            payload = payloads[slot_payload[slot]]
            visual = payload["visual"]
            return (visual["transform"], payload["payload_transform"], visual.get("layers"), visual.get("cast_shadow"))

        # What the clips really show: frames per (channel, slot) and every
        # adjacent change (channel, a, b), the loop wrap of a looping clip included.
        frames_shown = collections.Counter()
        changes = collections.Counter()
        change_sites = []                        # (clip, channel, frame, a, b)
        for clip_name, clip in rig["clips"].items():
            looped = clip["loop"] != 0
            for channel, runs in clip["channels"].items():
                sequence = expand(runs)
                count = len(sequence)
                for index, slot in enumerate(sequence):
                    if slot >= 0:
                        frames_shown[(channel, str(slot))] += 1
                    if index + 1 == count and not looped:
                        continue
                    nxt = sequence[(index + 1) % count]
                    if nxt != slot and slot >= 0 and nxt >= 0:
                        changes[(channel, str(slot), str(nxt))] += 1
                        change_sites.append((clip_name, channel, index, str(slot), str(nxt)))
        used_slots = sorted({slot for (_, slot) in frames_shown if slot in slot_mesh}, key=int)
        mesh_slots = collections.OrderedDict()
        for slot in used_slots:
            mesh_slots.setdefault(slot_mesh[slot], []).append(slot)
        channel_slots = collections.defaultdict(set)
        for (channel, slot) in frames_shown:
            if slot in slot_mesh:
                channel_slots[channel].add(slot)

        # Candidates: meshes with a source model, no sprite children, one placement.
        candidates = collections.OrderedDict()
        ineligible = {}
        for mesh, slots in mesh_slots.items():
            entry = description(mesh)
            visual = payloads[slot_payload[slots[0]]]["visual"]
            if entry is None:
                ineligible[mesh] = "no source model (per-instance prelit mesh)"
            elif visual["children"]:
                ineligible[mesh] = "visual has sprite children"
            elif any(f"{rig['family']}:{slot}" in dropped for slot in slots):
                ineligible[mesh] = "excluded by --drop-slot"
            elif len({local_of(slot) for slot in slots}) != 1:
                ineligible[mesh] = "slot aliases place the mesh differently"
            else:
                candidates[mesh] = entry

        # Class of every ordered mesh pair the clips play.
        pair_class = {}

        def class_of(a, b):
            if a not in slot_mesh or b not in slot_mesh:
                return "empty", {}
            mesh_a, mesh_b = slot_mesh[a], slot_mesh[b]
            if mesh_a == mesh_b:
                return "same_mesh", {}
            key = (mesh_a, mesh_b)
            if key not in pair_class:
                if mesh_a in ineligible or mesh_b in ineligible:
                    pair_class[key] = ("ineligible", {"detail": ineligible.get(mesh_a) or ineligible.get(mesh_b)})
                else:
                    da, db = candidates[mesh_a], candidates[mesh_b]
                    kind, facts = classify_pair(da[0], da[1], db[0], db[1], models)
                    if kind in TWEEN_CLASSES and local_of(a) != local_of(b):
                        facts = dict(facts, detail=f"would be {kind}; the two payloads place the mesh differently")
                        kind = "placement_differs"
                    pair_class[key] = (kind, facts)
                distinct_pairs[pair_class[key][0]] += 1
            return pair_class[key]

        def header(kind, mesh, signature):
            mesh_description, _ = candidates[mesh]
            local = local_of(mesh_slots[mesh][0])
            return {
                "id": f"{kind}_{mesh_slots[mesh][0]}",
                "kind": kind,
                "signature": signature,
                "base": {"mesh": mesh, "slots": mesh_slots[mesh]},
                "visual_transform": local[0],
                "payload_transform": local[1],
                "layers": local[2],
                "cast_shadow": local[3],
                "points": mesh_description["points"],
                "surfaces": [
                    {"name": s["name"], "material": s["material"], "vertices": s["vertex_count"]}
                    for s in mesh_description["surfaces"]
                ],
                "shapes": [],
                "channels": [],
            }

        # Exact groups: an equivalence relation, so a signature partitions them.
        groups = []
        exact_classes = collections.OrderedDict()
        for mesh, (mesh_description, _) in candidates.items():
            key = (exact_signature(mesh_description), local_of(mesh_slots[mesh][0]))
            exact_classes.setdefault(key, []).append(mesh)
        for (signature, _), members in exact_classes.items():
            if len(members) < 2:
                continue
            group = header("exact", members[0], signature)
            for channel in sorted(channel_slots, key=int):
                if len({slot_mesh[slot] for slot in channel_slots[channel]} & set(members)) >= 2:
                    group["channels"].append(channel)
            if not group["channels"]:
                continue
            base_description, base_model = candidates[members[0]]
            for mesh in members[1:]:
                other_description, other_model = candidates[mesh]
                kind, facts = classify_pair(base_description, base_model, other_description, other_model, models)
                assert kind == "exact", (kind, facts)
                group["shapes"].append({
                    "name": f"slot_{mesh_slots[mesh][0]}",
                    "mesh": mesh,
                    "slots": mesh_slots[mesh],
                    "class": "exact",
                    "max_point_motion": facts["max_point_motion"],
                    "corner_map": corner_map(base_description, other_description, base_model, other_model),
                })
            groups.append(group)
        exact_of = {}
        for group in groups:
            for channel in group["channels"]:
                for slot in group["base"]["slots"] + [slot for shape in group["shapes"] for slot in shape["slots"]]:
                    exact_of[(channel, slot)] = group["id"]

        # Transition shapes: one tween mesh per SOURCE frame mesh, with a shape
        # for every compatible frame mesh that follows it somewhere.
        gates = {}
        parents = {}
        for clip_name, clip in rig["clips"].items():
            clip_gates = tween_gates(models, clip_name, clip, args.transform_policy)
            if clip_gates is None:
                totals["clips_without_source_animation"] += 1
                continue
            gates[clip_name] = clip_gates
            parents[clip_name] = tween_parents(models, clip)
            for flags in clip_gates.values():
                gate_codes.update(flags)
        sources = collections.OrderedDict()      # mesh a -> {mesh b: shape}, channels
        tween_pairs = {}
        for clip_name, channel, frame, a, b in change_sites:
            kind, facts = class_of(a, b)
            flags = gates.get(clip_name, {}).get(channel)
            admitted = flags is not None and frame < len(flags) and flags[frame] == "1"
            change_classes[kind] += 1
            if kind in TWEEN_CLASSES:
                change_handling[(kind, "tweened" if admitted else "stepped: transform not admitted")] += 1
            else:
                change_handling[(kind, "stepped: " + kind)] += 1
            if kind not in TWEEN_CLASSES:
                continue
            tween_pairs[f"{a}>{b}"] = kind
            if not admitted:
                continue
            mesh_a, mesh_b = slot_mesh[a], slot_mesh[b]
            source = sources.setdefault(mesh_a, {"targets": collections.OrderedDict(), "channels": set()})
            source["channels"].add(channel)
            if mesh_b not in source["targets"]:
                da, db = candidates[mesh_a], candidates[mesh_b]
                source["targets"][mesh_b] = {
                    "name": f"to_{mesh_slots[mesh_b][0]}",
                    "mesh": mesh_b,
                    "slots": mesh_slots[mesh_b],
                    "class": kind,
                    "max_point_motion": facts["max_point_motion"],
                    "uv_differing_corners": facts["uv_differing_corners"],
                    "uv_max_texels": facts["uv_max_texels"],
                    "flipped_quads": facts["flipped_quads"],
                    "corner_map": corner_map(da[0], db[0], da[1], db[1]),
                }
                assert source["targets"][mesh_b]["corner_map"] is not None, (mesh_a, mesh_b)
        transitions = []
        for mesh_a in sorted(sources, key=lambda mesh: int(mesh_slots[mesh][0])):
            source = sources[mesh_a]
            entry = header("tween", mesh_a, exact_signature(candidates[mesh_a][0]))
            entry["channels"] = sorted(source["channels"], key=int)
            entry["shapes"] = sorted(source["targets"].values(), key=lambda shape: int(shape["slots"][0]))
            transitions.append(entry)

        channels_out = {}
        for channel in sorted(rig["channels"], key=int):
            totals["channels"] += 1
            shown_meshes = {slot_mesh[slot] for slot in channel_slots[channel]}
            if len(shown_meshes) < 2:
                totals["channels_single_mesh"] += 1
                continue
            totals["channels_multi_mesh"] += 1
            shown = sum(frames_shown[(channel, slot)] for slot in channel_slots[channel])
            exact = sum(frames_shown[(channel, slot)] for slot in channel_slots[channel] if (channel, slot) in exact_of)
            totals["multi_mesh_frame_samples"] += shown
            totals["multi_mesh_frame_samples_in_exact_groups"] += exact
            channels_out[channel] = {"frame_samples": shown, "frame_samples_in_exact_groups": exact}
        totals["rigs"] += 1
        totals["meshes_shown_by_multi_mesh_channels"] += len({slot_mesh[slot] for channel in channels_out for slot in channel_slots[channel]})
        totals["meshes_in_exact_groups"] += sum(1 + len(group["shapes"]) for group in groups)
        totals["tween_source_meshes"] += len(transitions)
        if groups:
            totals["rigs_with_exact_group"] += 1
        if transitions:
            totals["rigs_with_transition_shapes"] += 1
        rigs_out.append({
            "key": rig["key"],
            "level": rig["level"],
            "family": rig["family"],
            "library": rig["library"],
            "actors": rig["actors"],
            "slots": {slot: {"mesh": slot_mesh[slot], "payload": slot_payload[slot]} for slot in used_slots},
            "ineligible": {mesh: reason for mesh, reason in ineligible.items()},
            "groups": groups,
            "transitions": transitions,
            "tween_pairs": tween_pairs,
            "pair_classes": {f"{a}>{b}": class_of(a, b)[0] for (_, a, b) in changes},
            "pair_details": {f"{a}>{b}": class_of(a, b)[1].get("detail", "") for (_, a, b) in changes},
            "pair_motion": {f"{a}>{b}": [class_of(a, b)[1].get(key) for key in ("point_motion", "part_size", "geometry_relation")] for (_, a, b) in changes},
            "tween_gates": gates if groups or transitions else {},
            "tween_parents": parents if groups or transitions else {},
            "channels": channels_out,
            "slots_without_mesh_surface": no_surface,
        })
    total_changes = sum(change_classes.values())
    report = {
        "tool": "spikes/001-animation-morph/tools/correlate.py",
        "rule": "original point index identity; exact = oriented triangle multiset + per-corner UV equality + material identity; "
                "transition shapes also admit corner-UV changes and pure quad-diagonal flips, which step at the source frame",
        "transform_policy": args.transform_policy,
        "dropped": sorted(dropped),
        "totals": dict(totals),
        "mesh_changes": total_changes,
        "mesh_changes_by_class": dict(change_classes),
        "mesh_changes_by_class_and_handling": {f"{kind}|{how}": count for (kind, how), count in sorted(change_handling.items())},
        "mesh_changes_tweened": sum(count for (kind, how), count in change_handling.items() if how == "tweened"),
        "distinct_mesh_pairs_by_class": dict(distinct_pairs),
        "transform_gate_codes": dict(gate_codes),
        "rigs": rigs_out,
        "seconds": round(time.time() - started, 2),
    }
    json.dump(report, open(args.output, "w"))
    summary = {k: report[k] for k in ("totals", "mesh_changes", "mesh_changes_tweened", "mesh_changes_by_class", "mesh_changes_by_class_and_handling", "distinct_mesh_pairs_by_class", "transform_gate_codes", "seconds")}
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
