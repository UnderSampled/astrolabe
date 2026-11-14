import json, sys, glob, re, statistics as st
def parse(path):
    lines = open(path, errors="replace").read().splitlines()
    warm = [json.loads(l[7:]) for l in lines if l.startswith("WARMUP ")]
    load = [json.loads(l[9:]) for l in lines if l.startswith("LOADTIME ")]
    in_fight = False; rows = []; prev = None
    for l in lines:
        if l.startswith("ROUTE ") and '"note":"wolves"' in l.replace(" ", ""): in_fight = True
        if l.startswith("PERF ") and "ai_usec_2s" in l:
            r = json.loads(l[5:])
            if in_fight and prev is not None:
                ticks = r["physics_frames"] - prev
                if ticks > 0:
                    w = sum(v for k, v in r["wolves"].items() if k.endswith("/ai"))
                    rows.append((r["ai_usec_2s"] / ticks, w / ticks, r["fps"]))
            prev = r["physics_frames"]
    rows = rows[1:]  # drop the row straddling the teleport
    return warm, load, rows
res = {}
for path in sorted(glob.glob(sys.argv[1] + "/*-[0-9].log")):
    b = re.search(r"/(gd|cs)-(\d)\.log", path)
    warm, load, rows = parse(path)
    ai = [r[0] for r in rows]; wolf = [r[1] for r in rows]
    d = res.setdefault(b.group(1), {"warm_ai_ms": [], "warm_ms": [], "load_level_ms": [], "load_start_ms": [], "ai_us_tick": [], "wolf_us_tick": []})
    for w in warm: d["warm_ai_ms"].append(w["ai_ms"]); d["warm_ms"].append(w["ms"])
    for x in load: d["load_level_ms" if "level" in x else "load_start_ms"].append(x["ms"])
    if ai: d["ai_us_tick"].append(st.median(ai)); d["wolf_us_tick"].append(st.median(wolf))
    print(b.group(0), "warm", [(w["ai_files"], w["ai_ms"]) for w in warm], "load", [x["ms"] for x in load], "ai/tick med %.0f us" % (st.median(ai) if ai else -1), "wolves/tick med %.1f us" % (st.median(wolf) if wolf else -1), "rows", len(rows))
for k, d in res.items():
    print(k, {n: [round(v, 1) for v in vs] for n, vs in d.items()})
