#!/usr/bin/env python3
"""Build the disposable spike preview project from ACCEPTED converted assets.

Copies the dependency closure of the selected levels' character rigs (actor
scenes, animation libraries, payload scenes, frame meshes, materials, textures,
cue resources) out of the canonical `godot/` project into an ignored preview
project at the SAME res:// paths. Nothing in the canonical project is written.
Every copied generated file is checked against the canonical
`generated/astrolabe-manifest.json` hash, so the classic base the spike reads is
provably the accepted converter output.
"""
import argparse
import ctypes
import ctypes.util
import hashlib
import json
import os
import re
import shutil
import struct
import sys
import time

REFERENCE = re.compile(rb"res://[A-Za-z0-9_\-./]+")
QUOTED = re.compile(rb'"(res://[^"\n]+)"')
IMPORTED = re.compile(rb"res://\.godot/imported/[A-Za-z0-9_\-./]+")

PROJECT = """; Disposable spike preview project (generated; see spikes/001-animation-morph).
config_version=5

[application]

config/name="Astrolabe animation-morph spike preview"
config/features=PackedStringArray("4.7")

[autoload]

LevelTransition="*res://spike/stubs/level_transition.gd"

[display]

window/size/viewport_width=1024
window/size/viewport_height=768

[editor]

import/use_multiple_threads=false

[rendering]

renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"

[astrolabe]

debug/strict_stand_ins=false
rendering/parity_lighting=true

[shader_globals]

source_sector_lights={
"type": "sampler2D",
"value": ""
}
"""


def find_zstd():
    for name in sorted(os.listdir("/gnu/store")) if os.path.isdir("/gnu/store") else []:
        candidate = os.path.join("/gnu/store", name, "lib/libzstd.so.1")
        if re.fullmatch(r"[a-z0-9]+-zstd-[0-9.]+-lib", name) and os.path.exists(candidate):
            return candidate
    return ctypes.util.find_library("zstd")


def inflate_rscc(data):
    """Godot FileAccessCompressed container ("RSCC", zstd blocks) to plain bytes."""
    mode, block_size, total = struct.unpack_from("<III", data, 4)
    assert mode == 2, f"unsupported RSCC compression mode {mode}"
    count = total // block_size + 1
    sizes = struct.unpack_from(f"<{count}I", data, 16)
    library = ctypes.CDLL(find_zstd())
    library.ZSTD_decompress.restype = ctypes.c_size_t
    library.ZSTD_decompress.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
    library.ZSTD_isError.argtypes = [ctypes.c_size_t]
    offset = 16 + 4 * count
    out = bytearray()
    buffer = ctypes.create_string_buffer(block_size)
    for size in sizes:
        written = library.ZSTD_decompress(buffer, block_size, data[offset:offset + size], size)
        assert not library.ZSTD_isError(written), "zstd block failed"
        out += buffer.raw[:written]
        offset += size
    assert len(out) >= total, (len(out), total)
    return bytes(out[:total])


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("canonical", help="canonical godot/ project (read only)")
    parser.add_argument("project", help="preview project to create/update")
    parser.add_argument("--level", action="append", required=True)
    parser.add_argument("--spike", help="spike godot/ sources to install as res://spike")
    args = parser.parse_args()
    canonical = os.path.realpath(args.canonical)
    project = os.path.realpath(args.project)
    assert not project.startswith(canonical + os.sep), "preview must live outside godot/"
    started = time.time()
    manifest = json.load(open(os.path.join(canonical, "generated/astrolabe-manifest.json")))
    hashes = manifest["files"]

    queue = []
    for level in args.level:
        base = f"generated/hype/levels/{level}"
        for sub in ("characters", "persos", "actors"):
            root = os.path.join(canonical, base, sub)
            for folder, _, names in os.walk(root):
                for name in names:
                    queue.append(os.path.relpath(os.path.join(folder, name), canonical))
    seen = set()
    copied = []
    missing = set()
    mismatched = []
    unlisted = 0
    while queue:
        relative = queue.pop()
        if relative in seen:
            continue
        seen.add(relative)
        source = os.path.join(canonical, relative)
        if os.path.isdir(source) or not os.path.exists(source):
            if not os.path.exists(source):
                missing.add(relative)
            continue
        data = open(source, "rb").read()
        if relative.startswith("generated/"):
            expected = hashes.get(relative)
            if expected is None:
                unlisted += 1  # Godot-owned sidecars (.import/.uid) are not manifest entries.
            elif hashlib.sha256(data).hexdigest() != expected:
                mismatched.append(relative)
        target = os.path.join(project, relative)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        if not os.path.exists(target) or open(target, "rb").read() != data:
            shutil.copyfile(source, target)
        copied.append((relative, len(data)))
        for sidecar in (relative + ".import", relative + ".uid"):
            if os.path.exists(os.path.join(canonical, sidecar)):
                queue.append(sidecar)
        binary = relative.endswith((".png", ".dds", ".wav", ".ctex", ".sample", ".ogg"))
        if relative.endswith(".import"):
            for match in IMPORTED.findall(data):
                queue.append(match.decode()[len("res://"):])
        elif not binary:
            if data[:4] == b"RSCC":
                data = inflate_rscc(data)
            for match in REFERENCE.findall(data):
                queue.append(match.decode()[len("res://"):].rstrip("."))
            if data[:4] not in (b"RSRC", b"RSCC"):
                for match in QUOTED.findall(data):  # text resources may quote paths with spaces
                    queue.append(match.decode("utf-8", "replace")[len("res://"):])
    assert not mismatched, f"copied files differ from the accepted manifest: {mismatched[:5]}"
    with open(os.path.join(project, "project.godot"), "w") as stream:
        stream.write(PROJECT)
    if args.spike:
        target = os.path.join(project, "spike")
        for folder, _, names in os.walk(args.spike):
            for name in names:
                if name.endswith((".gd", ".tscn", ".tres", ".gdshader")):
                    source = os.path.join(folder, name)
                    destination = os.path.join(target, os.path.relpath(source, args.spike))
                    os.makedirs(os.path.dirname(destination), exist_ok=True)
                    shutil.copyfile(source, destination)
    report = {
        "canonical": canonical,
        "canonical_manifest_sha256": sha256(os.path.join(canonical, "generated/astrolabe-manifest.json")),
        "godot_version": manifest.get("godot_version"),
        "levels": args.level,
        "files": len(copied),
        "bytes": sum(size for _, size in copied),
        "manifest_verified_files": sum(1 for path, _ in copied if path in hashes),
        "unlisted_sidecars": unlisted,
        "unresolved_references": sorted(missing)[:200],
        "unresolved_reference_count": len(missing),
        "seconds": round(time.time() - started, 2),
    }
    os.makedirs(os.path.join(project, "report"), exist_ok=True)
    json.dump(report, open(os.path.join(project, "report/setup.json"), "w"), indent=1)
    json.dump(
        {path: hashes[path] for path, _ in copied if path in hashes},
        open(os.path.join(project, "report/classic-base.sha256.json"), "w"),
        indent=0,
        sort_keys=True,
    )
    print(json.dumps({k: v for k, v in report.items() if k != "unresolved_references"}))
    print("unresolved sample:", sorted(missing)[:12], file=sys.stderr)


if __name__ == "__main__":
    main()
