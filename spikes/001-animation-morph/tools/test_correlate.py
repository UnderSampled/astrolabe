#!/usr/bin/env python3
"""Negative and edge cases of the frame-mesh correlation rule (synthetic models).

Every case starts from the same nominated pair: same material (texture) and
same point count, which is all "texture file + vertex count" can say. The rule
must then accept only true correspondences and name why it rejects the rest.

    python3 spikes/001-animation-morph/tools/test_correlate.py [report.json]
"""
import copy
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import correlate  # noqa: E402


class NoTextures:
    def texture(self, material, root):
        return {"texture": "texture:/test", "size": [64, 64]}


def model(points, triangles, uv_indices, texcoords, material="fix:/materials/test"):
    return {
        "positions": points,
        "normals": [[0.0, 0.0, 1.0] for _ in points],
        "submeshes": [{
            "source_index": 0,
            "material": material,
            "triangles": triangles,
            "uv_indices": uv_indices,
            "texcoords": texcoords,
        }],
    }


# A bent strip: two quads, six points; point 1/4 carry a UV seam (two UVs each).
POINTS = [[0, 0, 0], [1, 0, 0], [2, 0, 0], [0, 1, 0], [1, 1, 0.2], [2, 1, 0]]
TRIANGLES = [[0, 1, 4], [0, 4, 3], [1, 2, 5], [1, 5, 4]]
TEXCOORDS = [[0, 0], [0.5, 0], [1, 0], [0, 1], [0.5, 1], [1, 1], [0.52, 0], [0.52, 1]]
UV_INDICES = [[0, 1, 4], [0, 4, 3], [6, 2, 5], [6, 5, 7]]
BASE = model(POINTS, TRIANGLES, UV_INDICES, TEXCOORDS)


def moved(source):
    out = copy.deepcopy(source)
    for point in out["positions"]:
        point[2] += 0.3 * point[0]
    return out


def relation(other, base=BASE):
    a = correlate.describe(base)
    b = correlate.describe(other)
    result = correlate.relate(a, base, b, other, NoTextures())
    mapping = correlate.corner_map(a, b, base, other) if result["relation"] in ("exact", "uv_animated", "retriangulated") else None
    return result, mapping, a, b


def corner_points(source):
    """Godot corner ordinal -> (point index, uv value) as the converter unrolls it."""
    out = []
    sub = source["submeshes"][0]
    for triangle, uvs in zip(sub["triangles"], sub["uv_indices"]):
        for corner in correlate.CORNER_ORDER:
            out.append((triangle[corner], tuple(sub["texcoords"][uvs[corner]])))
    return out


def main():
    cases = []

    def case(name, other, expected, check_map=False, base=BASE):
        result, mapping, _, _ = relation(other, base)
        ok = result["relation"] == expected
        detail = {"name": name, "expected": expected, "got": result["relation"], "reasons": result["reasons"]}
        if check_map and mapping is not None:
            # Every base corner must map to the frame corner of the same point (and UV when exact).
            base_corners = corner_points(base)
            other_corners = corner_points(other)
            same_point = all(base_corners[k][0] == other_corners[v][0] for k, v in enumerate(mapping[0]["corners"]))
            same_uv = all(base_corners[k][1] == other_corners[v][1] for k, v in enumerate(mapping[0]["corners"]))
            detail["map_same_point"] = same_point
            detail["map_same_uv"] = same_uv
            ok = ok and same_point and (same_uv or expected != "exact")
        detail["ok"] = ok
        cases.append(detail)

    # 1. The good case: same indices and UVs, points moved.
    case("points moved, same triangles and UVs", moved(BASE), "exact", check_map=True)

    # 2. Triangle list reordered and each triangle rotated: still the same oriented triangles.
    shuffled = moved(BASE)
    sub = shuffled["submeshes"][0]
    order = [2, 0, 3, 1]
    sub["triangles"] = [TRIANGLES[i][1:] + TRIANGLES[i][:1] for i in order]
    sub["uv_indices"] = [UV_INDICES[i][1:] + UV_INDICES[i][:1] for i in order]
    case("triangle order and corner rotation differ", shuffled, "exact", check_map=True)

    # 3. UV table reordered but every corner keeps its UV value.
    reindexed = moved(BASE)
    sub = reindexed["submeshes"][0]
    permutation = [7, 6, 5, 4, 3, 2, 1, 0]
    sub["texcoords"] = [TEXCOORDS[permutation.index(i)] for i in range(8)]
    sub["uv_indices"] = [[permutation[u] for u in tri] for tri in UV_INDICES]
    case("UV table reindexed, corner UV values kept", reindexed, "exact", check_map=True)

    # 4. One corner's UV value changed (per-frame UV animation).
    uv_changed = moved(BASE)
    uv_changed["submeshes"][0]["texcoords"][4] = [0.5, 0.9]
    case("one UV value changed", uv_changed, "uv_animated")

    # 5. UV seam assignment swapped between the triangles around the seam point.
    seam = moved(BASE)
    seam["submeshes"][0]["uv_indices"] = [[0, 6, 4], [0, 4, 3], [1, 2, 5], [1, 5, 7]]
    case("UV seam sides swapped", seam, "uv_animated")

    # 6. A quad's diagonal flipped (re-triangulated bend).
    flipped = moved(BASE)
    flipped["submeshes"][0]["triangles"] = [[0, 1, 3], [1, 4, 3], [1, 2, 5], [1, 5, 4]]
    flipped["submeshes"][0]["uv_indices"] = [[0, 1, 3], [1, 4, 3], [6, 2, 5], [6, 5, 7]]
    case("quad diagonal flipped", flipped, "retriangulated")
    result, _, _, _ = relation(flipped)
    cases[-1]["skew_measured"] = result["retriangulation_skew"]
    cases[-1]["ok"] = cases[-1]["ok"] and result["retriangulation_skew"] > 0.0

    # 7. Every triangle wound the other way.
    mirrored = moved(BASE)
    mirrored["submeshes"][0]["triangles"] = [[t[0], t[2], t[1]] for t in TRIANGLES]
    mirrored["submeshes"][0]["uv_indices"] = [[u[0], u[2], u[1]] for u in UV_INDICES]
    case("winding reversed", mirrored, "mirrored")

    # 8. Same geometry and UVs, another material (a texture swap, not a morph).
    material = moved(BASE)
    material["submeshes"][0]["material"] = "fix:/materials/other"
    case("material differs", material, "material_switch")

    # 9. Same texture and same VERTEX COUNT, but point indices mean something else.
    renumbered = moved(BASE)
    sigma = [3, 5, 0, 4, 1, 2]
    renumbered["positions"] = [renumbered["positions"][sigma.index(i)] for i in range(6)]
    renumbered["submeshes"][0]["triangles"] = [[0, 2, 5], [0, 5, 1], [2, 4, 3], [2, 3, 5]]
    case("same texture and count, unrelated point numbering", renumbered, "unrelated")

    # 10. One point more (count differs).
    extra = moved(BASE)
    extra["positions"].append([3, 0, 0])
    extra["normals"].append([0.0, 0.0, 1.0])
    case("point count differs", extra, "unrelated")

    # 11. One triangle fewer.
    fewer = moved(BASE)
    fewer["submeshes"][0]["triangles"] = TRIANGLES[:3]
    fewer["submeshes"][0]["uv_indices"] = UV_INDICES[:3]
    case("triangle count differs", fewer, "unrelated")

    # 12. Double-sided faces (each triangle twice, opposite windings) stay exact.
    double = model(POINTS, TRIANGLES + [[t[0], t[2], t[1]] for t in TRIANGLES], UV_INDICES + [[u[0], u[2], u[1]] for u in UV_INDICES], TEXCOORDS)
    case("double-sided faces", moved(double), "exact", check_map=True, base=double)

    # 13. The same triangle listed twice (true duplicates) keeps a one-to-one map.
    duplicate = model(POINTS, TRIANGLES + [TRIANGLES[0]], UV_INDICES + [UV_INDICES[0]], TEXCOORDS)
    result, mapping, _, _ = relation(moved(duplicate), duplicate)
    one_to_one = mapping is not None and len(set(mapping[0]["corners"])) == len(mapping[0]["corners"])
    cases.append({"name": "duplicate triangle keeps a bijection", "expected": "exact", "got": result["relation"], "ok": result["relation"] == "exact" and one_to_one})

    # 14. A frame without per-point normals cannot be a shape of one that has them.
    no_normals = moved(BASE)
    no_normals["normals"] = []
    case("normal channel presence differs", no_normals, "unrelated")

    # 15. Exact signatures: equal only for exact pairs.
    signature = correlate.exact_signature(correlate.describe(BASE))
    cases.append({"name": "exact signature equal for exact pair", "ok": signature == correlate.exact_signature(correlate.describe(shuffled))})
    cases.append({"name": "exact signature differs for uv_animated pair", "ok": signature != correlate.exact_signature(correlate.describe(uv_changed))})
    cases.append({"name": "exact signature differs for retriangulated pair", "ok": signature != correlate.exact_signature(correlate.describe(flipped))})

    failed = [c for c in cases if not c["ok"]]
    report = {"cases": len(cases), "failed": len(failed), "results": cases}
    if len(sys.argv) > 1:
        json.dump(report, open(sys.argv[1], "w"), indent=1)
    for c in cases:
        print(("ok   " if c["ok"] else "FAIL ") + c["name"] + (f" -> {c.get('got')}" if "got" in c else ""))
    print(f"{len(cases) - len(failed)}/{len(cases)} correlation cases pass")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
