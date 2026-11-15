#!/usr/bin/env python3
"""Collect the spike's measured results into one summary (build side).

Reads the JSON reports the steps wrote under <project>/report and the
generator manifest; writes <project>/report/summary.json and prints the tables
the README quotes. It measures nothing itself.
"""
import glob
import json
import os
import sys

NAMES = {
    "a6c988d014633c1f": "Hype (manoir, fix:/families/1)",
    "c9e7e8f35924bf99": "Gogood (manoir, level:/families/27)",
    "2abd369493b72a4d": "pigeon (manoir, level:/families/35)",
    "6b4c8190b4de5682": "crow (brigand, level:/families/48)",
}


def load(path):
    return json.load(open(path)) if os.path.exists(path) else None


def main():
    project = sys.argv[1]
    report = os.path.join(project, "report")
    summary = {}
    setup = load(f"{report}/setup.json")
    inventory = load(f"{report}/inventory.json")
    correlation = load(f"{report}/correlation.json")
    convert = load(f"{report}/convert.json")
    manifest = load(f"{project}/modern/animation-morph/manifest.json")
    summary["inputs"] = {
        "classic_base_files": setup["files"], "classic_base_bytes": setup["bytes"],
        "manifest_verified_files": setup["manifest_verified_files"],
        "canonical_manifest_sha256": setup["canonical_manifest_sha256"],
        "levels": setup["levels"], "godot": setup["godot_version"],
        "rigs": len(inventory["rigs"]), "clips": sum(len(r["clips"]) for r in inventory["rigs"]),
        "actor_scenes": inventory["actor_scenes"], "scan_seconds": inventory["seconds"],
        "correlate_seconds": correlation["seconds"],
    }
    totals = correlation["totals"]
    swaps = correlation["adjacent_swap_frames_by_relation"]
    swap_total = sum(swaps.values())
    summary["coverage"] = {
        "totals": totals,
        "swap_frames": swaps,
        "swap_frame_shares": {k: round(100.0 * v / swap_total, 1) for k, v in swaps.items()},
        "distinct_pairs": correlation["distinct_swapped_mesh_pairs_by_relation"],
        "exact_frame_share_of_multi_mesh_channels": round(100.0 * totals["multi_mesh_frames_exact_morph"] / totals["multi_mesh_frames"], 1),
        "close_frame_share_of_multi_mesh_channels": round(100.0 * totals["multi_mesh_frames_close_morph"] / totals["multi_mesh_frames"], 1),
    }
    rigs = {}
    for rig in convert["rigs"]:
        key = rig["key"]
        entry = {"name": NAMES.get(key, rig["family"]), "seconds": rig["seconds"], "clips": rig["clips"]}
        directory = rig["directory"].replace("res://", project + "/")
        classic_library = next(r["library"] for r in correlation["rigs"] if r["key"] == key).replace("res://", project + "/")
        entry["bytes"] = {
            "classic_library": os.path.getsize(classic_library),
            "morph_library": os.path.getsize(directory + "/morph.animations.res") if os.path.exists(directory + "/morph.animations.res") else 0,
            "tween_library": os.path.getsize(directory + "/smooth.animations.res") if os.path.exists(directory + "/smooth.animations.res") else 0,
            "morph_meshes": sum(g["bytes"] for g in rig["groups"]),
            "classic_frame_meshes_they_cover": sum(g["classic_frame_mesh_bytes"] for g in rig["groups"]),
            "actor_scenes": sum(os.path.getsize(a["path"].replace("res://", project + "/")) for a in rig["actors"]),
        }
        entry["groups"] = [{"id": g["id"], "shapes": g["shapes"], "vertices": g["vertices"], "surfaces": g["surfaces"], "channels": g["channels"]} for g in rig["groups"]]
        plan = next(r for r in correlation["rigs"] if r["key"] == key)
        shown = sum(c["frames_shown"] for c in plan["channels"].values())
        entry["multi_mesh_channel_frames"] = shown
        entry["exact_morph_frames"] = sum(c["frames_exact_morph"] for c in plan["channels"].values())
        verify = load(f"{report}/verify-{key}.json")
        if verify:
            entry["stepped"] = {
                "clips": verify["morph_stepped"]["clips"], "frames": verify["morph_stepped"]["frames"],
                "samples": verify["morph_stepped"]["samples"], "mismatching_samples": verify["morph_stepped"]["mismatching_samples"],
                "triangles_compared": verify["morph_stepped"]["triangles_compared"], "vertices_paired": verify["morph_stepped"]["vertices_paired"],
                "max_position_error": verify["morph_stepped"]["max_position_error"], "rms_position_error": verify["morph_stepped"]["rms_position_error"],
                "max_normal_error_degrees": verify["morph_stepped"]["max_normal_error_degrees"],
                "uv_mismatches": verify["morph_stepped"]["uv_mismatches"], "material_mismatches": verify["morph_stepped"]["material_mismatches"],
                "whole_actor_samples": verify["morph_stepped_whole_actor"]["samples"], "whole_actor_mismatching": verify["morph_stepped_whole_actor"]["mismatching_samples"],
                "runtime_steps": verify["morph_runtime_advance"]["steps"], "runtime_mismatching": verify["morph_runtime_advance"]["mismatching_steps"],
                "structure": {m: {k: v for k, v in s.items() if k != "problems"} | {"problems": len(s["problems"])} for m, s in verify["structure"].items()},
                "actor_bounds_diagonal": verify["actor_bounds_diagonal"], "seconds": verify["seconds"],
            }
        tween = load(f"{report}/verify-tween-{key}.json")
        if tween:
            entry["tween"] = {k: tween[k] for k in ("A_source_frame_times", "B_between_frames", "C_loop_boundary", "declared_by_generator", "seconds")}
            entry["tween"]["D_runtime_advance"] = {k: v for k, v in tween["D_runtime_advance"].items() if k != "clips"}
        renders = {}
        for path in glob.glob(f"{report}/render-{key}-*.json"):
            r = load(path)
            renders["unshaded" if path.endswith("-unshaded.json") else "lit"] = {
                "clip": r["clip"], "frames": r["frames"], "fps": r["fps"],
                "morph_at_source_frames": r["at_source_frames"], "morph_between_frames": r["between_frames"],
                "tween_at_source_frames": r["smooth_vs_classic_at_source_frames"],
                "drawn_pixels_mean": round(sum(f["drawn_pixels"] for f in r["per_frame"]) / max(1, len(r["per_frame"]))),
            }
        entry["render"] = renders
        costs = {}
        for what in ("classic", "alternate"):
            c = load(f"{report}/cost-{key}-{what}.json")
            if c:
                costs[what] = {k: c[k] for k in ("load_ms", "instantiate_ms", "static_memory_bytes", "nodes", "resources", "animation_advance", "clip")}
                rendered = load(f"{report}/cost-{key}-{what}-rendered.json")
                if rendered:
                    costs[what]["renderer"] = rendered.get("renderer")
        entry["cost"] = costs
        demo = load(f"{report}/preview-demo-{key}.json")
        if demo:
            entry["control_demo"] = {k: demo[k] for k in ("switches", "failures", "loop_wraps_during_demo", "clip", "scene")}
        rigs[key] = entry
    summary["rigs"] = rigs
    summary["generator"] = {"assets": len(manifest["assets"]), "options": manifest["options"], "convert_seconds": convert["seconds"],
                            "bytes": sum(a["bytes"] for a in manifest["assets"].values())}
    overrides = {}
    for tag in ("baseline", "regen-same", "regen-changed", "invalidated", "restored"):
        check = load(f"{report}/override-check-{tag}.json")
        if check:
            overrides[tag] = {"summary": check["summary"], "effects": {}}
            for who in ("crow", "pigeon"):
                effect = load(f"{report}/override-effect-{tag}-{who}.json")
                if effect:
                    applied = effect["applied"]
                    overrides[tag]["effects"][who] = {
                        "refused": effect["refused"], "scene_used": effect["scene_used"].split("/")[-1],
                        "user_bytes_unchanged": all(effect["user_bytes_unchanged"].values()),
                        "user_material_active": applied.get("user_material_is_override"),
                        "active_albedo_color": applied.get("active_albedo_color"),
                        "user_clip_peak_weight": (applied.get("user_clip") or {}).get("peak_weight_received_by_mesh"),
                        "generated_clip_peak_weight": (applied.get("user_clip") or {}).get("generated_clip_peak_weight"),
                        "group_nodes": applied.get("group_nodes_from_current_base"),
                        "mean_drawn_color": (effect.get("render") or {}).get("mean_drawn_color"),
                        "refusal_reasons": effect["refusal_reasons"],
                    }
    summary["overrides"] = overrides
    for name in ("edit-reload", "pack-toggle", "correlate-cases", "engine-facts"):
        summary[name] = load(f"{report}/{name}.json")
    json.dump(summary, open(f"{report}/summary.json", "w"), indent=1)

    def mb(value):
        return f"{value / 1e6:.2f}"

    print("| Actor | multi-mesh channel frames | exact morph frames | classic lib MB | morph lib MB | tween lib MB | frame meshes covered KB | morph meshes KB |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for key, e in rigs.items():
        b = e["bytes"]
        print(f"| {e['name']} | {e['multi_mesh_channel_frames']:,} | {e['exact_morph_frames']:,} | {mb(b['classic_library'])} | {mb(b['morph_library'])} | {mb(b['tween_library'])} | {b['classic_frame_meshes_they_cover'] / 1e3:.1f} | {b['morph_meshes'] / 1e3:.1f} |")
    print()
    print("| Actor | clips | frames | samples | mismatching | whole-actor | runtime steps | max pos err | max normal err |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for key, e in rigs.items():
        s = e.get("stepped")
        if s:
            print(f"| {e['name']} | {s['clips']} | {s['frames']:,} | {s['samples']:,} | {s['mismatching_samples']} | {s['whole_actor_mismatching']}/{s['whole_actor_samples']} | {s['runtime_mismatching']}/{s['runtime_steps']} | {s['max_position_error']} | {s['max_normal_error_degrees']} |")
    print()
    for key, e in rigs.items():
        t = e.get("tween")
        if t:
            a, b, c, d, g = t["A_source_frame_times"], t["B_between_frames"], t["C_loop_boundary"], t["D_runtime_advance"], t["declared_by_generator"]
            print(f"{e['name']}: A frames {a['frames']} transform-mismatch {a['channel_transform_mismatches']} draw-mismatch {a['converted_channel_draw_mismatches']} whole {a['whole_actor_draw_mismatches']}/{a['whole_actor_frames']};"
                  f" B samples {b['samples']} tweened {b['tweened_channel_checks']} held {b['held_channel_checks']} mismatch {b['transform_mismatches']} maxerr {b['max_transform_error']:.2e};"
                  f" mesh tween/stepped/classic {b['mesh_tween_samples']}/{b['mesh_stepped_samples']}/{b['mesh_classic_fallback_samples']} weight-mismatch {b['mesh_weight_mismatches']} vertex maxerr {b['max_vertex_error']:.2e} over {b['vertex_checks']};"
                  f" C wrap tweened {c['wrap_tweened_channel_checks']} held {c['wrap_held_channel_checks']} mismatch {c['wrap_mismatches']};"
                  f" D steps {d['steps']} pos {d['position_mismatches']} frame {d['frame_index_mismatches']} wraps {d['loop_wraps_crossed']};"
                  f" declared swaps {g['mesh_swaps']} tweened {g['mesh_swaps_tweened']} incompatible {g['mesh_swaps_stepped_incompatible_geometry']} source-conditions {g['mesh_swaps_stepped_source_conditions']} transform tweened {g['transform_intervals_tweened']} held {g['transform_changes_held']}")
    print()
    for key, e in rigs.items():
        for shading, r in e["render"].items():
            m, n, t = r["morph_at_source_frames"], r["morph_between_frames"], r["tween_at_source_frames"]
            print(f"{e['name']} {shading} {r['clip']} ({r['frames']} frames, ~{r['drawn_pixels_mean']} drawn px): morph at frames {m['identical']}/{m['compared']} identical, max diff {m['max_channel_difference'] * 255:.0f}/255 on <= {m['max_differing_pixels']} px; between {n['identical']}/{n['compared']}; tween at frames {t['identical']}/{t['compared']} identical, max {t['max_channel_difference'] * 255:.0f}/255 on <= {t['max_differing_pixels']} px")
    print()
    for key, e in rigs.items():
        for what, c in e["cost"].items():
            adv = {m: round(v["microseconds_per_advance"], 1) for m, v in c["animation_advance"].items()}
            tracks = {m: v["tracks"] for m, v in c["animation_advance"].items()}
            ren = c.get("renderer", {}).get("per_frame") if c.get("renderer") else None
            print(f"{e['name']} {what}: load {c['load_ms']:.0f} ms, instantiate {c['instantiate_ms']:.1f} ms, static memory {c['static_memory_bytes'] / 1e6:.1f} MB, nodes {c['nodes']}, advance us {adv} tracks {tracks} draw {ren}")


if __name__ == "__main__":
    main()
