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
    ledger = load(f"{report}/diagnose-all.json")
    summary["coverage"] = {
        "totals": correlation["totals"],
        "mesh_changes": correlation["mesh_changes"],
        "mesh_changes_by_class": correlation["mesh_changes_by_class"],
        "mesh_changes_tweened": correlation["mesh_changes_tweened"],
        "distinct_mesh_pairs_by_class": correlation["distinct_mesh_pairs_by_class"],
        "transform_gate_codes": correlation["transform_gate_codes"],
        "ledger": ledger,
    }
    rigs = {}
    for rig in convert["rigs"]:
        key = rig["key"]
        entry = {"name": NAMES.get(key, rig["family"]), "seconds": rig["seconds"], "clips": rig["clips"]}
        directory = rig["directory"].replace("res://", project + "/")
        plan = next(r for r in correlation["rigs"] if r["key"] == key)
        classic_library = plan["library"].replace("res://", project + "/")

        def size(name):
            return os.path.getsize(directory + "/" + name) if os.path.exists(directory + "/" + name) else 0

        entry["bytes"] = {
            "classic_library": os.path.getsize(classic_library),
            "morph_library": size("morph.animations.res"),
            "tween_library": size("smooth.animations.res"),
            "exact_group_meshes": sum(g["bytes"] for g in rig["groups"]),
            "classic_frame_meshes_in_exact_groups": sum(g["classic_frame_mesh_bytes"] for g in rig["groups"]),
            "transition_meshes": sum(g["bytes"] for g in rig["transitions"]),
            "actor_scenes": sum(os.path.getsize(a["path"].replace("res://", project + "/")) for a in rig["actors"]),
        }
        entry["exact_groups"] = [{"id": g["id"], "shapes": g["shapes"], "vertices": g["vertices"], "surfaces": g["surfaces"], "channels": g["channels"]} for g in rig["groups"]]
        entry["transition_meshes"] = len(rig["transitions"])
        entry["transition_shapes"] = sum(g["shapes"] for g in rig["transitions"])
        entry["multi_mesh_frame_samples"] = sum(c["frame_samples"] for c in plan["channels"].values())
        entry["frame_samples_in_exact_groups"] = sum(c["frame_samples_in_exact_groups"] for c in plan["channels"].values())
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
            entry["tween"] = {k: tween[k] for k in ("A_source_frame_times", "B_between_frames", "C_loop_boundary", "E_observed", "E_declaration_mismatches",
                                                    "mesh_changes_tweened_by_class", "mesh_changes_stepped_by_reason", "seconds")}
            entry["tween"]["D_runtime_advance"] = {k: v for k, v in tween["D_runtime_advance"].items() if k != "clips"}
        renders = {}
        for path in sorted(glob.glob(f"{report}/render-{key}-*.json")):
            if "experiment" in path:
                continue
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
        clip_ledger = sorted(glob.glob(f"{report}/diagnose-*-{key}-*.json"))
        rigs[key] = entry
    summary["rigs"] = rigs
    summary["reference_clip"] = load(f"{report}/diagnose-hype-state_361.json")
    summary["generator"] = {"assets": len(manifest["assets"]), "options": manifest["options"], "convert_seconds": convert["seconds"],
                            "bytes": sum(a["bytes"] for a in manifest["assets"].values())}
    overrides = {}
    for path in sorted(glob.glob(f"{report}/override-check-*.json")):
        tag = os.path.basename(path)[len("override-check-"):-len(".json")]
        check = load(path)
        overrides[tag] = {"summary": check["summary"], "effects": {}}
        for effect_path in sorted(glob.glob(f"{report}/override-effect-{tag}-*.json")):
            who = os.path.basename(effect_path)[len(f"override-effect-{tag}-"):-len(".json")]
            effect = load(effect_path)
            applied = effect["applied"]
            overrides[tag]["effects"][who] = {
                "refused": effect["refused"], "scene_used": effect["scene_used"].split("/")[-1],
                "verdicts": effect["generator_verdicts"],
                "user_bytes_unchanged": all(effect["user_bytes_unchanged"].values()),
                "user_material_active": applied.get("user_material_is_override"),
                "active_albedo_color": applied.get("active_albedo_color"),
                "user_clip_peak_weight": (applied.get("user_clip") or {}).get("peak_weight_received_by_mesh"),
                "generated_clip_peak_weight": (applied.get("user_clip") or {}).get("generated_clip_peak_weight"),
                "mean_drawn_color": (effect.get("render") or {}).get("mean_drawn_color"),
                "refusal_reasons": effect["refusal_reasons"],
            }
    summary["overrides"] = overrides
    for name in ("edit-reload", "pack-toggle", "correlate-cases", "engine-facts"):
        summary[name] = load(f"{report}/{name}.json")
    json.dump(summary, open(f"{report}/summary.json", "w"), indent=1)

    def mb(value):
        return f"{value / 1e6:.2f}"

    if ledger:
        total = ledger["mesh_changes"]
        print(f"tested data: {total} mesh changes; tweened before {ledger['tweened_before']} ({100.0 * ledger['tweened_before'] / total:.1f}%), now {ledger['tweened_now']} ({100.0 * ledger['tweened_now'] / total:.1f}%)")
        print("  now by class:", ledger["tweened_now_by_class"])
        print("  stepped by reason:", ledger["stepped_now_by_reason"])
        print()
    print("| Actor | mesh changes in its clips | tweened | stepped | classic lib MB | morph lib MB | tween lib MB | exact meshes KB | transition meshes KB |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for key, e in rigs.items():
        b, c = e["bytes"], e["clips"]
        print(f"| {e['name']} | {c['mesh_changes']:,} | {c['mesh_changes_tweened']:,} | {c['mesh_changes_stepped']:,} | {mb(b['classic_library'])} | {mb(b['morph_library'])} | {mb(b['tween_library'])} | {b['exact_group_meshes'] / 1e3:.1f} | {b['transition_meshes'] / 1e3:.1f} |")
    print()
    for key, e in rigs.items():
        c = e["clips"]
        print(f"{e['name']}: tweened by class {c['tweened_by_class']}; stepped by reason {c['stepped_by_reason']}; tracks classic {c['classic_tracks']} morph {c['morph_tracks']} ({c['morph']} clips) tween {c['smooth_tracks']} ({c['smooth']} clips); transition meshes {e['transition_meshes']} with {e['transition_shapes']} shapes")
    print()
    print("| Actor | clips | frames | samples | mismatching | whole-actor | runtime steps | max pos err | max normal err | track structure problems (morph/tween) |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for key, e in rigs.items():
        s = e.get("stepped")
        if s:
            print(f"| {e['name']} | {s['clips']} | {s['frames']:,} | {s['samples']:,} | {s['mismatching_samples']} | {s['whole_actor_mismatching']}/{s['whole_actor_samples']} | {s['runtime_mismatching']}/{s['runtime_steps']} | {s['max_position_error']} | {s['max_normal_error_degrees']} | {s['structure'].get('morph', {}).get('problems', '-')}/{s['structure'].get('smooth', {}).get('problems', '-')} |")
    print()
    for key, e in rigs.items():
        t = e.get("tween")
        if t:
            a, b, c, d = t["A_source_frame_times"], t["B_between_frames"], t["C_loop_boundary"], t["D_runtime_advance"]
            print(f"{e['name']}: A frames {a['frames']} transform-mismatch {a['channel_transform_mismatches']} draw-mismatch {a['converted_channel_draw_mismatches']} whole {a['whole_actor_draw_mismatches']}/{a['whole_actor_frames']};"
                  f" B samples {b['samples']} transform tweened {b['tweened_channel_checks']} held {b['held_channel_checks']} mismatch {b['transform_mismatches']} maxerr {b['max_transform_error']:.2e};"
                  f" mesh-state checks {b['mesh_state_checks']} mismatch {b['mesh_state_mismatches']} vertex maxerr {b['max_vertex_error']:.2e} over {b['vertex_checks']} uv mismatch {b['uv_mismatches']}/{b['uv_checks']};"
                  f" C wrap transforms tweened {c['wrap_tweened_channel_checks']} held {c['wrap_held_channel_checks']} mismatch {c['wrap_mismatches']} mesh tweened {c['wrap_mesh_changes_tweened']} stepped {c['wrap_mesh_changes_stepped']};"
                  f" D steps {d['steps']} pos {d['position_mismatches']} frame {d['frame_index_mismatches']} wraps {d['loop_wraps_crossed']};"
                  f" E {t['E_observed']} declaration mismatches {t['E_declaration_mismatches']}")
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
    print()
    for tag, entry in overrides.items():
        print(tag, entry["summary"])
        for who, effect in entry["effects"].items():
            print(f"   {who}: refused {effect['refused']} uses {effect['scene_used']} bytes-unchanged {effect['user_bytes_unchanged']} material {effect['active_albedo_color']} clip weight {effect['user_clip_peak_weight']} (generated {effect['generated_clip_peak_weight']}) {effect['refusal_reasons'][:1]}")


if __name__ == "__main__":
    main()
