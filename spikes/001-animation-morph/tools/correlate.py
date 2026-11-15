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

Correspondence rule
  Texture identity plus vertex count only nominates candidates. Two frame
  models correspond when, per source element (submesh):
    * the same material (hence texture) is used and the point count is equal;
    * points are identified by their original index;
    * the triangle lists are the same multiset of oriented point triples
      (order and rotation may differ; a reversed triple is a different triangle);
    * every (triangle, point) corner has the same UV value.
  That is `exact`: a Godot blend shape reproduces the frame bit for bit, because
  blend shapes carry positions/normals only and share topology, UVs, colours and
  material with their base.

  Weaker relations are reported and never used for the parity representation:
    uv_animated     same oriented triangles, some corner UV values differ
    retriangulated  same points/material, some triangles differ (e.g. a flipped
                    quad diagonal); may also have UV differences
    mirrored        same triangles with reversed winding
    material_switch same geometry signature, different material (texture swap)
    unrelated       different point count or element structure

  `close` (opt-in modernization only) admits uv_animated/retriangulated frames
  under explicit tolerances and keeps the base frame's topology and UVs.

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
    if material_differs and result["relation"] not in ("material_switch", "unrelated"):
        result["reasons"].append("material differs")
        result["relation"] = "unrelated" if result["relation"] != "exact" else "material_switch"
    return result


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


def tween_gates(models, clip_name, clip):
    """Per channel, which frame intervals the ORIGINAL engine's (dormant)
    interpolation would have admitted for the channel's transform.

    Static reading of GAM_PlayAnim: 00436810 admits an interval only when the
    next frame uses the same hierarchy table, and at the last frame only when
    the state's next state is itself; 00436990 pairs the current sample with the
    next frame's sample in the SAME column and requires the same channel and
    kind; 004330f0 interpolates object-kind samples only; 004369e0 returns the
    current or next matrix unchanged when either sample has no matrix.
    Hierarchy tables are compared by value here (the engine compares pointers).

    Returns {godot channel key: "0101..."} with one flag per frame f for the
    interval f -> f+1 (the last flag is the wrap to frame 0), or None when the
    source clip is unavailable.
    """
    animation = models.asset(clip.get("source_animation") or "")
    if animation is None or len(animation["frames"]) != clip["frames"]:
        return None
    frames = animation["frames"]
    samples = animation["samples"]
    count = len(frames)
    state = int(clip_name.rsplit("_", 1)[1])
    self_loop = clip.get("source_state_next", -1) == state
    gates = {}
    for index, frame in enumerate(frames):
        target = index + 1
        wrap = target == count
        if wrap:
            target = 0
        nxt = frames[target]
        admitted = count > 1 and frame["hierarchy"] == nxt["hierarchy"] and (not wrap or self_loop)
        occurrences = collections.Counter()
        for column, sample_index in enumerate(frame["samples"]):
            sample = samples[sample_index]
            channel = sample["channel"]
            if channel is None:
                continue
            key = str(channel + 256 * occurrences[channel])
            occurrences[channel] += 1
            ok = admitted and column < len(nxt["samples"])
            if ok:
                other = samples[nxt["samples"][column]]
                ok = (
                    other["channel"] == channel
                    and sample["kind"] == "Object" and other["kind"] == "Object"
                    and sample["transform"] is not None and other["transform"] is not None
                )
            flags = gates.setdefault(key, ["0"] * count)
            flags[index] = "1" if ok else "0"
    return {key: "".join(flags) for key, flags in gates.items()}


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
    parser.add_argument("--close-uv-texels", type=float, default=16.0, help="opt-in close mode: max UV drift in texels")
    parser.add_argument("--close-skew", type=float, default=0.12, help="opt-in close mode: max retriangulation skew (source units)")
    parser.add_argument("--close-min-shared", type=float, default=0.6, help="opt-in close mode: min shared-triangle ratio")
    parser.add_argument("--drop-slot", action="append", default=[], help="family:slot excluded from groups (override-invalidation demo)")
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
    transition_relations = collections.Counter()
    distinct_pairs = {}
    rigs_out = []
    reject_examples = collections.defaultdict(list)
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

        # What the clips really show.
        frames_shown = collections.Counter()   # (channel, slot)
        swaps = collections.Counter()          # (channel, a, b)
        for clip in rig["clips"].values():
            for channel, runs in clip["channels"].items():
                sequence = expand(runs)
                for index, slot in enumerate(sequence):
                    if slot >= 0:
                        frames_shown[(channel, str(slot))] += 1
                    if index + 1 < len(sequence):
                        nxt = sequence[index + 1]
                        if nxt != slot and slot >= 0 and nxt >= 0:
                            swaps[(channel, str(slot), str(nxt))] += 1
        used_slots = sorted({slot for (_, slot) in frames_shown if slot in slot_mesh}, key=int)
        mesh_slots = collections.OrderedDict()
        for slot in used_slots:
            mesh_slots.setdefault(slot_mesh[slot], []).append(slot)
        channel_slots = collections.defaultdict(set)
        for (channel, slot) in frames_shown:
            if slot in slot_mesh:
                channel_slots[channel].add(slot)

        # Candidates: meshes with a source model, no sprite children, not dropped.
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

        def group_channels(member_meshes):
            out = []
            for channel in sorted(channel_slots, key=int):
                shown = {slot_mesh[slot] for slot in channel_slots[channel]} & set(member_meshes)
                if len(shown) >= 2:
                    out.append(channel)
            return out

        def header(kind, base, members, signature):
            base_description, _ = candidates[base]
            local = local_of(mesh_slots[base][0])
            return {
                "id": f"{kind}_{mesh_slots[base][0]}",
                "kind": kind,
                "signature": signature,
                "base": {"mesh": base, "slots": mesh_slots[base]},
                "visual_transform": local[0],
                "payload_transform": local[1],
                "layers": local[2],
                "cast_shadow": local[3],
                "points": base_description["points"],
                "surfaces": [
                    {"name": s["name"], "material": s["material"], "vertices": s["vertex_count"]}
                    for s in base_description["surfaces"]
                ],
                "shapes": [],
                "excluded": [],
                "channels": group_channels(members),
            }

        groups = []
        # Exact groups: an equivalence relation, so a signature partitions them.
        exact_classes = collections.OrderedDict()
        for mesh, (mesh_description, _) in candidates.items():
            key = (exact_signature(mesh_description), local_of(mesh_slots[mesh][0]))
            exact_classes.setdefault(key, []).append(mesh)
        exact_of = {}
        for (signature, _), members in exact_classes.items():
            if len(members) < 2:
                continue
            group = header("exact", members[0], members, signature)
            if not group["channels"]:
                continue
            base_description, base_model = candidates[members[0]]
            for mesh in members[1:]:
                other_description, other_model = candidates[mesh]
                relation = relate(base_description, base_model, other_description, other_model, models)
                assert relation["relation"] == "exact", relation
                group["shapes"].append({
                    "name": f"slot_{mesh_slots[mesh][0]}",
                    "mesh": mesh,
                    "slots": mesh_slots[mesh],
                    "relation": "exact",
                    "max_point_motion": relation["max_point_motion"],
                    "corner_map": corner_map(base_description, other_description, base_model, other_model),
                })
            for mesh in members:
                exact_of[mesh] = group["id"]
            groups.append(group)
        # Close groups (opt-in only): same structure, relation to the base within tolerance.
        structure_classes = collections.OrderedDict()
        for mesh, (mesh_description, _) in candidates.items():
            key = (structure_key(mesh_description), local_of(mesh_slots[mesh][0]))
            structure_classes.setdefault(key, []).append(mesh)
        close_of = {}
        for (structure, _), members in structure_classes.items():
            if len(members) < 2:
                continue
            base = members[0]
            base_description, base_model = candidates[base]
            signature = hashlib.sha256(repr(structure).encode()).hexdigest()[:20]
            group = header("close", base, members, signature)
            accepted = [base]
            for mesh in members[1:]:
                other_description, other_model = candidates[mesh]
                relation = relate(base_description, base_model, other_description, other_model, models)
                reason = None
                if relation["relation"] not in ("exact", "uv_animated", "retriangulated"):
                    reason = relation["relation"] + ": " + "; ".join(relation["reasons"])
                elif relation["uv_max_texels"] > args.close_uv_texels:
                    reason = f"UV drift {relation['uv_max_texels']:.1f} texels > {args.close_uv_texels}"
                elif relation["retriangulation_skew"] > args.close_skew:
                    reason = f"retriangulation skew {relation['retriangulation_skew']:.4f} > {args.close_skew}"
                elif relation["shared_triangles"] < args.close_min_shared * relation["triangles"]:
                    reason = f"shared triangles {relation['shared_triangles']}/{relation['triangles']} < {args.close_min_shared}"
                mapping = None if reason else corner_map(base_description, other_description, base_model, other_model)
                if reason is None and mapping is None:
                    reason = "a base point has no corner in the frame's element"
                if reason:
                    group["excluded"].append({"mesh": mesh, "slots": mesh_slots[mesh], "reason": reason})
                    continue
                accepted.append(mesh)
                group["shapes"].append({
                    "name": f"slot_{mesh_slots[mesh][0]}",
                    "mesh": mesh,
                    "slots": mesh_slots[mesh],
                    "relation": relation["relation"],
                    "max_point_motion": relation["max_point_motion"],
                    "uv_max_delta": relation["uv_max_delta"],
                    "uv_max_texels": relation["uv_max_texels"],
                    "uv_differing_corners": relation["uv_differing_corners"],
                    "shared_triangles": relation["shared_triangles"],
                    "triangles": relation["triangles"],
                    "retriangulation_skew": relation["retriangulation_skew"],
                    "corner_map": mapping,
                })
            group["channels"] = group_channels(accepted)
            if not group["shapes"] or not group["channels"]:
                continue
            # A close group that is exactly one exact group needs no second mesh.
            same = {exact_of.get(mesh) for mesh in accepted}
            if len(same) == 1 and None not in same and all(shape["relation"] == "exact" for shape in group["shapes"]):
                exact_group = next(g for g in groups if g["id"] == next(iter(same)))
                if [exact_group["base"]["mesh"]] + [s["mesh"] for s in exact_group["shapes"]] == accepted:
                    group["same_as"] = exact_group["id"]
            for mesh in accepted:
                close_of[mesh] = group["id"]
            groups.append(group)

        # Swap accounting: why each frame-to-frame mesh change is or is not a morph.
        channels_out = {}
        for channel in sorted(rig["channels"], key=int):
            totals["channels"] += 1
            shown_meshes = {slot_mesh[slot] for slot in channel_slots[channel]}
            if len(shown_meshes) < 2:
                totals["channels_single_mesh"] += 1
                continue
            totals["channels_multi_mesh"] += 1
            rejects = []
            for (c, a, b), count in swaps.items():
                if c != channel:
                    continue
                if a not in slot_mesh or b not in slot_mesh:
                    transition_relations["to/from sprite-only or empty slot"] += count
                    continue
                mesh_a, mesh_b = slot_mesh[a], slot_mesh[b]
                if mesh_a == mesh_b:
                    transition_relations["same mesh (slot alias)"] += count
                    continue
                pair = tuple(sorted((mesh_a, mesh_b)))
                if pair not in distinct_pairs:
                    if pair[0] in ineligible or pair[1] in ineligible:
                        reason = ineligible.get(pair[0]) or ineligible.get(pair[1])
                        relation = {"relation": "ineligible", "reasons": [reason]}
                    else:
                        da, db = candidates[pair[0]], candidates[pair[1]]
                        relation = relate(da[0], da[1], db[0], db[1], models)
                        if relation["relation"] == "exact" and local_of(mesh_slots[pair[0]][0]) != local_of(mesh_slots[pair[1]][0]):
                            relation = dict(relation, relation="unrelated", reasons=["local placement differs"])
                    distinct_pairs[pair] = relation
                relation = distinct_pairs[pair]
                transition_relations[relation["relation"]] += count
                if relation["relation"] != "exact":
                    rejects.append({"from": a, "to": b, "frames": count, **relation})
                    if len(reject_examples[relation["relation"]]) < 6:
                        reject_examples[relation["relation"]].append({
                            "rig": rig["key"], "family": rig["family"], "channel": channel,
                            "from_mesh": mesh_a, "to_mesh": mesh_b, **relation,
                        })
            exact_groups = [g for g in groups if g["kind"] == "exact" and channel in g["channels"]]
            close_groups = [g for g in groups if g["kind"] == "close" and channel in g["channels"]]

            def covered(selected):
                meshes = set()
                for g in selected:
                    meshes.add(g["base"]["mesh"])
                    meshes.update(s["mesh"] for s in g["shapes"])
                return sum(frames_shown[(channel, slot)] for slot in channel_slots[channel] if slot_mesh[slot] in meshes)

            shown = sum(frames_shown[(channel, slot)] for slot in channel_slots[channel])
            totals["multi_mesh_frames"] += shown
            totals["multi_mesh_frames_exact_morph"] += covered(exact_groups)
            totals["multi_mesh_frames_close_morph"] += covered(close_groups)
            if exact_groups:
                totals["channels_with_exact_group"] += 1
            if close_groups:
                totals["channels_with_close_group"] += 1
            channels_out[channel] = {
                "frames_shown": shown,
                "frames_exact_morph": covered(exact_groups),
                "frames_close_morph": covered(close_groups),
                "exact_groups": [g["id"] for g in exact_groups],
                "close_groups": [g["id"] for g in close_groups],
                "rejected_swaps": rejects,
            }
        totals["rigs"] += 1
        if any(g["kind"] == "exact" for g in groups):
            totals["rigs_with_exact_group"] += 1
        if any(g["kind"] == "close" for g in groups):
            totals["rigs_with_close_group"] += 1
        gates = {}
        gate_totals = collections.Counter()
        if groups:
            for clip_name, clip in rig["clips"].items():
                clip_gates = tween_gates(models, clip_name, clip)
                if clip_gates is None:
                    gate_totals["clips_without_source"] += 1
                    continue
                gates[clip_name] = clip_gates
                for flags in clip_gates.values():
                    gate_totals["intervals"] += len(flags)
                    gate_totals["admitted"] += flags.count("1")
        rigs_out.append({
            "key": rig["key"],
            "level": rig["level"],
            "family": rig["family"],
            "library": rig["library"],
            "actors": rig["actors"],
            "tween_gates": gates,
            "tween_gate_totals": dict(gate_totals),
            "slots": {slot: {"mesh": slot_mesh[slot], "payload": slot_payload[slot]} for slot in used_slots},
            "ineligible": {mesh: reason for mesh, reason in ineligible.items()},
            "groups": groups,
            "channels": channels_out,
            "slots_without_mesh_surface": no_surface,
        })
    pair_relations = collections.Counter(r["relation"] for r in distinct_pairs.values())
    report = {
        "tool": "spikes/001-animation-morph/tools/correlate.py",
        "rule": "original point index identity + oriented triangle multiset + per-corner UV equality + material identity",
        "close_tolerances": {
            "uv_texels": args.close_uv_texels, "skew": args.close_skew, "min_shared": args.close_min_shared,
        },
        "dropped": sorted(dropped),
        "totals": dict(totals),
        "adjacent_swap_frames_by_relation": dict(transition_relations),
        "distinct_swapped_mesh_pairs_by_relation": dict(pair_relations),
        "reject_examples": reject_examples,
        "rigs": rigs_out,
        "seconds": round(time.time() - started, 2),
    }
    json.dump(report, open(args.output, "w"))
    summary = {k: report[k] for k in ("totals", "adjacent_swap_frames_by_relation", "distinct_swapped_mesh_pairs_by_relation", "seconds")}
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
