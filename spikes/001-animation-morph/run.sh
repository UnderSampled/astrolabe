#!/usr/bin/env bash
# Driver for the animation-morph spike. Every step reads ACCEPTED converted
# assets (a hash-checked copy) and writes only under the ignored
# output/spikes/animation-morph/. Nothing in godot/, disc/ or src/ is written.
#
#   spikes/001-animation-morph/run.sh <step> [args]
#
# Pipeline, in order:
#   setup           copy the selected levels' character closure into the preview project
#   rete            source models with ORIGINAL point/UV indices (accepted converter binary)
#   scan            inventory: which frame mesh each channel shows at each source frame
#   correlate       original-index correlation plan + source-condition tween gates
#   diagnose        every mesh change: class, tweened or stepped, and why
#   cases           correlation negative/edge cases (synthetic)
#   facts           measured Godot 4.7.2 facts the converter relies on (rendered)
#   convert         generate morph meshes, alternate libraries, inherited actor scenes
#   skin            consolidated alternate: skeleton + merged rigidly skinned meshes (needs convert)
#   guard-test      the converter refuses a plan that mislabels a UV-animated pair
# Proof:
#   verify          stepped morph == classic, every clip/frame/between frames/runtime advance
#   verify-tween    opt-in tween: source frames, between frames, loop boundary, playback identity
#   edit-skin       user edit of the merged asset survives a fresh process and a regeneration
#   verify-skin     consolidated alternate draws the original at every source frame; tween against the parts' tween
#   render          rendered comparisons: pixel statistics (lit and unshaded), slow and normal-speed videos
#   render-before-after   Hype reference clip: original | first tween design | tween now | where they differ
#   stutter         the reported stand-up stutter: continuity traces + focused checks (and the red baseline)
#   render-stutter  before/after videos of the stand-up: whole actor and legs, 4x slower and normal speed
#   render-merged   the merged skinned asset against the original and the per-part tween (needs skin)
#   render-check    rendered pixel regression of the merged asset (needs skin)
#   controls        scripted run of the preview's visible controls
#   cost            load, memory, animation advance and draw counts
#   edit-reload     edit/save/reload of generated native resources (two processes)
#   pack-toggle     what a same-path resource pack does to a live scene
#   override-setup  two USER edits through the real editor + adopt
#   override-demo   regenerate (same, changed, invalidating, restored) against those edits
#   check-base      the classic base copies are still the accepted converter output
#   summary         collect every report into report/summary.json
# Interactive:
#   preview --rig <key> [--scene res://overrides/...]    (needs a display)
# Low level:
#   headless <script> ... | rendered <script> ...
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SPIKE="$REPO/spikes/001-animation-morph"
OUT="$REPO/output/spikes/animation-morph"
PROJECT="$OUT/project"
LEVELS="${SPIKE_LEVELS:-manoir brigand}"
# Demo rigs: Hype, Gogood, pigeon (manoir), crow (brigand).
RIG_NAMES=(hype gogood pigeon crow)
RIG_KEYS=(a6c988d014633c1f c9e7e8f35924bf99 2abd369493b72a4d 6b4c8190b4de5682)
RIG_FOCUS=(morph actor actor actor)
RIG_ZOOM=(0.55 1.3 1.0 1.0)
# Hype is rendered on the clip of the user's reference videos; the others on
# the clip with the most tweened mesh changes.
RIG_CLIP=(state_361 "" "" "")
# shellcheck disable=SC1090
. "$HOME/.local/share/astrolabe-dev/env.sh" >/dev/null 2>&1
cd "$REPO"
mkdir -p "$OUT/logs" "$OUT/xdg"
export XDG_DATA_HOME="$OUT/xdg/data" XDG_CONFIG_HOME="$OUT/xdg/config" XDG_CACHE_HOME="$OUT/xdg/cache"

level_args() { for level in $LEVELS; do printf -- '--level %s ' "$level"; done; }
rete_args() { for level in $LEVELS; do printf -- '--rete %s=%s ' "$level" "$OUT/rete/$level"; done; }
rig_args() { for key in "${RIG_KEYS[@]}"; do printf -- '--rig %s ' "$key"; done; }

sync_scripts() {
  mkdir -p "$PROJECT/spike" "$PROJECT/addons/spike_user_edit"
  cp "$SPIKE/godot/editor_addon/plugin.cfg" "$SPIKE/godot/editor_addon/plugin.gd" "$PROJECT/addons/spike_user_edit/"
  (cd "$SPIKE/godot" && find . -type f \( -name '*.gd' -o -name '*.tscn' -o -name '*.tres' -o -name '*.gdshader' \) ! -path './editor_addon/*' -print0 \
    | while IFS= read -r -d '' f; do mkdir -p "$PROJECT/spike/$(dirname "$f")"; cp "$f" "$PROJECT/spike/$f"; done)
}

# Headless Godot script with an owned log; a script that never quits is a failure.
headless() {
  local name="$1"; shift
  sync_scripts
  timeout "${SPIKE_TIMEOUT:-900}" godot --headless --path "$PROJECT" --log-file "$OUT/logs/${SPIKE_LOG:-$name}.log" --script "res://spike/$name.gd" -- "$@"
}

# Rendered Godot script on a private virtual display (software GL).
rendered() {
  local name="$1"; shift
  sync_scripts
  env -u DISPLAY -u WAYLAND_DISPLAY timeout "${SPIKE_TIMEOUT:-1800}" xvfb-run -a -s '-screen 0 1280x800x24' \
    godot --path "$PROJECT" --audio-driver Dummy --resolution "${SPIKE_RESOLUTION:-1152x412}" --log-file "$OUT/logs/${SPIKE_LOG:-$name-rendered}.log" \
    --script "res://spike/$name.gd" -- "$@"
}

# <frames dir> <fps> [gif]: frames -> <dir>.mp4 (+ .gif), a six-frame contact
# sheet <dir>-contact.png, then the frames are removed (they are regenerable).
encode() {
  local dir="$1" fps="$2" count step
  count="$(find "$dir" -name 'frame_*.png' | wc -l)"
  step=$(( count / 6 > 0 ? count / 6 : 1 ))
  ffmpeg -loglevel error -y -framerate "$fps" -i "$dir/frame_%04d.png" -c:v libx264 -pix_fmt yuv420p -crf 14 -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" "$dir.mp4"
  if [ "${3:-}" = gif ]; then
    ffmpeg -loglevel error -y -framerate "$fps" -i "$dir/frame_%04d.png" -vf "fps=$(( fps > 25 ? 25 : fps )),split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse" -loop 0 "$dir.gif"
  fi
  ffmpeg -loglevel error -y -i "$dir/frame_%04d.png" -vf "select='not(mod(n\,$step))',scale=iw/2:-1,tile=3x2" -frames:v 1 "$dir-contact.png"
  rm -rf "$dir"
}

clip_fps() {  # <rig key>: source frame rate of the clip the last parity render used
  python3 -c "import json,glob,sys; print(int([json.load(open(g)) for g in sorted(glob.glob(sys.argv[1])) if 'unshaded' not in g and 'experiment' not in g][-1]['fps']))" "$PROJECT/report/render-$1-*.json"
}

editor_edit() {  # <job json>: one scripted USER edit through the real headless editor
  sync_scripts
  printf '%s' "$1" > "$PROJECT/report/edit-job.json"
  rm -f "$PROJECT/report/edit-result.json"
  grep -q '^\[editor_plugins\]' "$PROJECT/project.godot" || printf '\n[editor_plugins]\n\nenabled=PackedStringArray("res://addons/spike_user_edit/plugin.cfg")\n' >> "$PROJECT/project.godot"
  timeout "${SPIKE_TIMEOUT:-900}" godot --headless --editor --path "$PROJECT" --log-file "$OUT/logs/${SPIKE_LOG:-editor-edit}.log" >/dev/null 2>&1 || true
  cat "$PROJECT/report/edit-result.json"
}

step="${1:-}"; shift || true
case "$step" in
  setup)
    # shellcheck disable=SC2046
    python3 "$SPIKE/tools/setup_preview.py" "$REPO/godot" "$PROJECT" $(level_args) --spike "$SPIKE/godot" ;;
  rete)
    BIN="$OUT/astrolabe-8ec8bcc.bin"
    [ -x "$BIN" ] || { echo "missing accepted converter copy $BIN (sha256 be2af1fa...; cp target/release/astrolabe built from 8ec8bcc)" >&2; exit 1; }
    for level in $LEVELS; do
      [ -d "$OUT/rete/$level" ] && continue
      "$BIN" import-openspace "$REPO/disc" "$OUT/rete/$level" --level "$level" > "$OUT/logs/rete-$level.log" 2>&1
      rm -rf "$OUT/rete/$level/sounds"
    done ;;
  scan)
    # shellcheck disable=SC2046
    headless scan $(level_args) --out res://report/inventory.json ;;
  correlate)
    # shellcheck disable=SC2046
    python3 "$SPIKE/tools/correlate.py" "$PROJECT/report/inventory.json" "$PROJECT/report/correlation.json" $(rete_args) "$@" ;;
  cases)
    python3 "$SPIKE/tools/test_correlate.py" "$PROJECT/report/correlate-cases.json" ;;
  facts)
    rendered engine_facts --out res://report/engine-facts.json ;;
  convert)
    # shellcheck disable=SC2046
    headless convert $(rig_args) "$@" ;;
  skin)
    # The consolidated alternate: one skeleton and merged skinned meshes per rig.
    # shellcheck disable=SC2046
    headless skin $(rig_args) | grep '^skin ' ;;
  edit-skin)
    # A user scene inheriting the merged asset, edited and saved in one process,
    # checked in another; then the generator re-runs on the same inputs.
    key=a6c988d014633c1f
    SPIKE_LOG=edit-skin-write headless edit_skin --rig "$key" --phase write | grep '^edit_skin'
    SPIKE_LOG=edit-skin-check headless edit_skin --rig "$key" --phase check | grep '^edit_skin'
    dir="$(python3 -c "import json,sys; print([r for r in json.load(open(sys.argv[1]))['rigs'] if r['rig']==sys.argv[2]][0]['scene'].replace('res://', sys.argv[3] + '/').rsplit('/', 1)[0])" "$PROJECT/report/skin.json" "$key" "$PROJECT")"
    before="$(cd "$dir" && sha256sum ./* | sort)"
    user_before="$(sha256sum "$PROJECT"/overrides/animation-morph/skinned/*)"
    SPIKE_LOG=edit-skin-regenerate headless skin --rig "$key" | grep -c '^skin' >/dev/null
    [ "$before" = "$(cd "$dir" && sha256sum ./* | sort)" ] && echo "regenerated merged asset: byte-identical" || echo "regenerated merged asset: CHANGED"
    [ "$user_before" = "$(sha256sum "$PROJECT"/overrides/animation-morph/skinned/*)" ] && echo "user scene: untouched by the generator" || echo "user scene: CHANGED"
    SPIKE_LOG=edit-skin-check-after headless edit_skin --rig "$key" --phase check | grep '^edit_skin' ;;
  verify-skin)
    status=0
    for key in "${RIG_KEYS[@]}"; do SPIKE_LOG="verify-skin-$key" SPIKE_TIMEOUT=3000 headless verify_skin --rig "$key" | grep '^verify_skin ' || status=1; done
    exit "$status" ;;
  guard-test)
    python3 - "$PROJECT" "${RIG_KEYS[@]}" <<'PY'
import json, sys
project, demo = sys.argv[1], set(sys.argv[2:])
plan = json.load(open(project + "/report/correlation.json"))
# A rig the demo does not convert, with a transition whose target changes corner UVs.
pick = None
for rig in plan["rigs"]:
    if rig["key"] in demo:
        continue
    for transition in rig["transitions"]:
        for shape in transition["shapes"]:
            if shape["class"] == "uv_step" and pick is None:
                pick = (rig, transition, shape)
rig, transition, shape = pick
fake = dict(transition, kind="exact", id="exact_" + transition["id"].split("_")[1], shapes=[dict(shape, name="slot_" + shape["name"].split("_")[1])])
rig["groups"], rig["transitions"] = [fake], []
plan["rigs"] = [rig]
json.dump(plan, open(project + "/report/correlation-tampered.json", "w"))
open(project + "/report/guard-rig.txt", "w").write(rig["key"])
print("tampered plan: rig %s, %s with %s declared exact (really %s, %.1f texels of UV change)" % (rig["key"], fake["id"], fake["shapes"][0]["name"], shape["class"], shape["uv_max_texels"]))
PY
    sync_scripts
    cp "$PROJECT/modern/animation-morph/manifest.json" "$OUT/logs/manifest-before-guard.json"
    if SPIKE_LOG=convert-guard headless convert --rig "$(cat "$PROJECT/report/guard-rig.txt")" --correlation res://report/correlation-tampered.json --report res://report/convert-tampered.json >/dev/null 2>&1; then
      echo "GUARD FAILED: tampered plan was converted"; exit 1
    fi
    grep -o 'convert: [^"]*exact group differs[^"]*' "$OUT/logs/convert-guard.log" | head -1 | cut -c1-220
    cmp -s "$PROJECT/modern/animation-morph/manifest.json" "$OUT/logs/manifest-before-guard.json" && echo "guard ok: conversion refused, manifest untouched" ;;
  verify)
    for key in "${RIG_KEYS[@]}"; do SPIKE_LOG="verify-$key" SPIKE_TIMEOUT=3000 headless verify --rig "$key" | grep '^verify '; done ;;
  verify-tween)
    for key in "${RIG_KEYS[@]}"; do SPIKE_LOG="verify-tween-$key" SPIKE_TIMEOUT=3000 headless verify_tween --rig "$key" | grep '^verify_tween '; done ;;
  render)
    # Per demo rig, all native renders at the same clip time, camera and light:
    #   <name>                                  original | morph stepped | tweened; lit frames, then
    #                                           unshaded statistics (pixel comparison in report/render-*.json)
    #   <name>-original-vs-tweened-slow         original | tweened, 8 samples per source frame, 1/4 speed
    #   <name>-original-vs-tweened-realtime-60fps   the same pair sampled at 60 Hz, normal speed
    for i in "${!RIG_KEYS[@]}"; do
      name="${RIG_NAMES[$i]}"; key="${RIG_KEYS[$i]}"; view=(--focus "${RIG_FOCUS[$i]}" --zoom "${RIG_ZOOM[$i]}")
      [ -n "${SPIKE_ONLY:-}" ] && [ "$SPIKE_ONLY" != "$name" ] && continue
      [ -n "${RIG_CLIP[$i]}" ] && view+=(--clip "${RIG_CLIP[$i]}")
      SPIKE_LOG="render-$name" rendered render --rig "$key" --out "$OUT/renders/$name" --substeps 4 --size 384 "${view[@]}" | grep '^render '
      SPIKE_LOG="render-$name-unshaded" rendered render --rig "$key" --out "$OUT/renders/$name" --substeps 4 --size 384 "${view[@]}" --unshaded --no-frames | grep '^render '
      fps="$(clip_fps "$key")"
      encode "$OUT/renders/$name" $((fps * 4)) gif
      SPIKE_RESOLUTION=960x508 SPIKE_LOG="render-$name-tween-slow" rendered render --rig "$key" --out "$OUT/renders/$name-original-vs-tweened-slow" \
        --panels classic,smooth --substeps 8 --size 480 "${view[@]}" >/dev/null
      encode "$OUT/renders/$name-original-vs-tweened-slow" $((fps * 2)) gif
      if [ $((60 % fps)) -eq 0 ]; then
        SPIKE_RESOLUTION=960x508 SPIKE_LOG="render-$name-tween-realtime" rendered render --rig "$key" --out "$OUT/renders/$name-original-vs-tweened-realtime-60fps" \
          --panels classic,smooth --substeps $((60 / fps)) --size 480 --loops 2 "${view[@]}" >/dev/null
        encode "$OUT/renders/$name-original-vs-tweened-realtime-60fps" 60
      fi
    done ;;
  render-before-after)
    # Hype reference clip: original | tween of the FIRST design | tween now |
    # where the two tweens draw differently (orange). The first design's
    # library is kept in known-good-1002/ (this workspace only); it plays on the
    # current scene, which still has the exact-group nodes.
    BEFORE="$OUT/known-good-1002/modern/animation-morph/levels/manoir/characters/hype__1670a51e/52fee926d907/smooth.animations.res"
    [ -f "$BEFORE" ] || { echo "no first-design library at $BEFORE" >&2; exit 1; }
    mkdir -p "$PROJECT/report/before" && cp "$BEFORE" "$PROJECT/report/before/hype-smooth.animations.res"
    common=(--rig a6c988d014633c1f --clip state_361 --panels classic,before,smooth --difference before,smooth --before-library res://report/before/hype-smooth.animations.res --size 420)
    # The whole actor, the camera held on the four limb channels the fix
    # reaches, and close-ups of one arm (channel 18) and the upper legs (22, 23).
    for shot in "whole --focus morph --zoom 0.55" "limbs --focus channels:18,19,22,23 --follow --zoom 0.8" \
                "arm --focus channels:18 --follow --zoom 1.0" "legs --focus channels:22,23 --follow --zoom 1.0"; do
      # shellcheck disable=SC2086
      set -- $shot; label="$1"; shift
      SPIKE_RESOLUTION=1680x448 SPIKE_LOG="render-before-after-$label-slow" rendered render "${common[@]}" "$@" --substeps 12 --out "$OUT/renders/hype-tween-before-vs-now-$label-slow" >/dev/null
      encode "$OUT/renders/hype-tween-before-vs-now-$label-slow" 40
      SPIKE_RESOLUTION=1680x448 SPIKE_LOG="render-before-after-$label-realtime" rendered render "${common[@]}" "$@" --substeps 3 --loops 2 --out "$OUT/renders/hype-tween-before-vs-now-$label-realtime-60fps" >/dev/null
      encode "$OUT/renders/hype-tween-before-vs-now-$label-realtime-60fps" 60
    done ;;
  stutter)
    # Hype stands back up in state_361 (lands at frame 102, rises through 128).
    # Continuity traces of the tween now and of the final-run-2 tween (kept in
    # this workspace only) checked by tools/stutter_check.py; that earlier
    # generation must fail the rigid and composition checks (red baseline).
    BEFORE="$OUT/known-good-final-run-2/hype-smooth.animations.res"
    trace=(--rig a6c988d014633c1f --clip state_361 --substeps 12 --frames 98:131 --follow 22,23 --vertices 18,20,22,23)
    SPIKE_LOG=trace-stutter-now headless trace "${trace[@]}" --mode smooth --out res://report/trace-stutter-now.json | grep '^trace'
    python3 "$SPIKE/tools/stutter_check.py" "$PROJECT/report/trace-stutter-now.json"
    if [ -f "$BEFORE" ]; then
      mkdir -p "$PROJECT/report/before" && cp "$BEFORE" "$PROJECT/report/before/hype-smooth-final-run-2.animations.res"
      SPIKE_LOG=trace-stutter-before headless trace "${trace[@]}" --mode before --before-library res://report/before/hype-smooth-final-run-2.animations.res \
        --out res://report/trace-stutter-before.json | grep '^trace'
      python3 "$SPIKE/tools/stutter_check.py" "$PROJECT/report/trace-stutter-before.json" --expect-fail composition,rigid
    else
      echo "no final-run-2 library at $BEFORE: red baseline skipped"
    fi ;;
  render-stutter)
    # Native samples only (no optical flow): 3 per source frame for normal
    # speed at 60 fps, 12 per source frame for 4x slower at 60 fps.
    #   whole  one fixed camera on the whole actor from frame 96 (landing) to the
    #          end: original | final-run-2 tween | tween now
    #   legs   upper legs from frame 101 to the end: the final-run-2 capture (camera
    #          following the mesh AABBs, final-run-2 tween) beside the original,
    #          the tween now and the merged skinned asset's tween under one fixed
    #          camera (needs skin)
    BEFORE="$OUT/known-good-final-run-2/hype-smooth.animations.res"
    [ -f "$BEFORE" ] || { echo "no final-run-2 library at $BEFORE" >&2; exit 1; }
    mkdir -p "$PROJECT/report/before" && cp "$BEFORE" "$PROJECT/report/before/hype-smooth-final-run-2.animations.res"
    before=(--before-library res://report/before/hype-smooth-final-run-2.animations.res --label "before=tweened, before this fix (final-run-2)")
    clip=(--rig a6c988d014633c1f --clip state_361 --size 420)
    for speed in "slow4x 12 1" "normal 3 2"; do
      # shellcheck disable=SC2086
      set -- $speed; label="$1"; substeps="$2"; loops="$3"
      SPIKE_RESOLUTION=1260x448 SPIKE_LOG="render-stutter-whole-$label" rendered render "${clip[@]}" "${before[@]}" --panels classic,before,smooth \
        --focus morph --zoom 0.9 --frames 96:131 --substeps "$substeps" --loops "$loops" --label "smooth=tweened now (rigid in-betweens)" \
        --out "$OUT/renders/hype-standup-whole-fixed-camera-$label" >/dev/null
      encode "$OUT/renders/hype-standup-whole-fixed-camera-$label" 60
      SPIKE_RESOLUTION=840x448 SPIKE_LOG="render-stutter-legs-before-$label" rendered render "${clip[@]}" "${before[@]}" --panels classic,before \
        --focus channels:22,23 --follow --follow-aim mesh-aabb --zoom 1.0 --frames 101:131 --substeps "$substeps" --loops "$loops" \
        --label "before=before: final-run-2 tween, camera on mesh AABB" --out "$OUT/renders/hype-standup-legs-$label-a" >/dev/null
      SPIKE_RESOLUTION=1260x448 SPIKE_LOG="render-stutter-legs-now-$label" rendered render "${clip[@]}" --panels classic,smooth,merged \
        --focus channels:22,23 --zoom 1.6 --frames 101:131 --substeps "$substeps" --loops "$loops" --label "classic=original frames, fixed camera" \
        --label "smooth=now: tween on the parts, fixed camera" --label "merged=now: tween on the merged skinned asset" --out "$OUT/renders/hype-standup-legs-$label-b" >/dev/null
      ffmpeg -loglevel error -y -framerate 60 -i "$OUT/renders/hype-standup-legs-$label-a/frame_%04d.png" -framerate 60 -i "$OUT/renders/hype-standup-legs-$label-b/frame_%04d.png" \
        -filter_complex "[0:v]crop=420:448:420:0[a];[a][1:v]hstack=inputs=2" -c:v libx264 -pix_fmt yuv420p -crf 16 "$OUT/renders/hype-standup-legs-$label.mp4"
      ffmpeg -loglevel error -y -i "$OUT/renders/hype-standup-legs-$label.mp4" -vf "select='not(mod(n\,24))',scale=iw/2:-1,tile=3x2" -frames:v 1 "$OUT/renders/hype-standup-legs-$label-contact.png"
    done ;;
  render-merged)
    # The consolidated asset (run.sh skin) against the original and the
    # per-part tween, Hype state_361, one fixed camera on the whole actor;
    # native samples only. 4x slower first (12 per source frame at 60 fps).
    clip=(--rig a6c988d014633c1f --clip state_361 --size 420 --focus morph --zoom 0.9 --frames 96:131)
    for speed in "slow4x 12 1" "normal 3 2"; do
      # shellcheck disable=SC2086
      set -- $speed; label="$1"; substeps="$2"; loops="$3"
      SPIKE_RESOLUTION=1260x448 SPIKE_LOG="render-merged-$label" rendered render "${clip[@]}" --panels classic,smooth,merged \
        --label "smooth=tween on the separate parts" --label "merged=tween on the merged skinned asset" \
        --substeps "$substeps" --loops "$loops" --out "$OUT/renders/hype-merged-asset-whole-$label" >/dev/null
      encode "$OUT/renders/hype-merged-asset-whole-$label" 60
    done
    # Source frames: the merged asset with the original frames against the
    # original, and where they draw differently (orange).
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG="render-merged-stepped" rendered render "${clip[@]}" --panels classic,skinned --difference classic,skinned \
      --substeps 1 --out "$OUT/renders/hype-merged-asset-original-frames" >/dev/null
    encode "$OUT/renders/hype-merged-asset-original-frames" 20 ;;
  render-check)
    # Rendered regression of the merged asset (pixels, not vertices): the
    # merged scene against the original at source frames (lit and unshaded),
    # on Hype's strongest squash clip, on Gogood's clip with most tweened
    # changes, and its tween against the per-part tween at quarter frames.
    # A pixel counts when a channel differs by more than 8/255.
    C="$OUT/renders/check"
    hype=(--rig a6c988d014633c1f --size 420 --focus morph --zoom 0.9 --no-frames)
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG=check-standup rendered render "${hype[@]}" --clip state_361 --frames 96:131 --substeps 1 --panels classic,skinned --difference classic,skinned --out "$C-standup-lit" | grep '^render difference'
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG=check-standup-unshaded rendered render "${hype[@]}" --clip state_361 --frames 96:131 --substeps 1 --panels classic,skinned --difference classic,skinned --unshaded --out "$C-standup-unshaded" | grep '^render difference'
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG=check-stretch rendered render "${hype[@]}" --clip state_160 --substeps 1 --panels classic,skinned --difference classic,skinned --out "$C-stretch-state_160" | grep '^render difference'
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG=check-gogood rendered render --rig c9e7e8f35924bf99 --size 420 --zoom 1.3 --no-frames --substeps 1 --panels classic,skinned --difference classic,skinned --out "$C-gogood" | grep '^render difference'
    SPIKE_RESOLUTION=1260x448 SPIKE_LOG=check-tween rendered render "${hype[@]}" --clip state_361 --frames 96:131 --substeps 4 --panels classic,smooth,merged --difference smooth,merged --out "$C-tween-state_361" | grep '^render difference'
    python3 - "$C" <<'PY'
import json, sys
limits = {"standup-lit": 10, "standup-unshaded": 10, "stretch-state_160": 10, "gogood": 10, "tween-state_361": 20}
failed = False
for name, limit in limits.items():
    worst = json.load(open(f"{sys.argv[1]}-{name}-difference.json"))["worst"]["over_8"]
    print(f"render-check {name}: worst {worst} px over 8/255 (limit {limit})", "ok" if worst <= limit else "FAILED")
    failed = failed or worst > limit
sys.exit(1 if failed else 0)
PY
    ;;
  controls)
    for i in "${!RIG_KEYS[@]}"; do
      sync_scripts
      env -u DISPLAY -u WAYLAND_DISPLAY timeout 300 xvfb-run -a -s '-screen 0 1280x800x24' godot --path "$PROJECT" --audio-driver Dummy --resolution 800x600 \
        --log-file "$OUT/logs/preview-demo-${RIG_NAMES[$i]}.log" res://spike/preview.tscn -- --rig "${RIG_KEYS[$i]}" --demo 8 --out "$OUT/renders/controls-${RIG_NAMES[$i]}" | grep '^preview demo'
    done ;;
  cost)
    for key in a6c988d014633c1f 6b4c8190b4de5682; do for what in classic alternate skinned; do
      SPIKE_LOG="cost-$what" headless cost --rig "$key" --what "$what" | grep '^cost '
      SPIKE_RESOLUTION=640x480 SPIKE_LOG="cost-$what-rendered" rendered cost --rig "$key" --what "$what" >/dev/null
    done; done ;;
  edit-reload)
    headless edit_reload --write | grep '^edit_reload'; headless edit_reload --read | grep '^edit_reload' ;;
  pack-toggle)
    headless pack_toggle --rig 6b4c8190b4de5682 >/dev/null 2>&1 || true
    python3 -c "
import json,sys; f=json.load(open(sys.argv[1])); a=f['after']
print(json.dumps({k:a[k] for k in ('bytes_at_classic_path_are_now_the_pack','load_default_cache_is_live_instance','cache_replace_is_live_instance','live_actor_has_group_nodes_for_the_replaced_clip')} | {'unload_api_exists': f['unload_api_exists']}))" "$PROJECT/report/pack-toggle.json" ;;
  override-setup)
    # Two USER edits through the real editor. One is made on the tween
    # alternate (a transition mesh and an edited tweened clip), one on the
    # stepped alternate (an exact-group mesh and an edited stepped clip).
    M=res://modern/animation-morph/levels
    editor_edit "{\"base_scene\": \"$M/brigand/characters/py__9be4a22f/06ed3fde26b1/actors/iCorbeau1_Brigand1__e7f5a32c9a.tscn\", \"folder\": \"res://overrides/animation-morph/crow-tween\", \"save_as\": \"res://overrides/animation-morph/crow-tween/Corbeau_tween_user.tscn\", \"group_node\": \"Channels/channel_2/Tween/tween_3\", \"library\": \"smooth\", \"clip\": \"state_0\", \"blend_track\": \"Channels/channel_2/Tween/tween_3:to_5\", \"exaggerate\": 1.3, \"tint\": [1.0, 0.5, 0.5]}" | grep -E '"ok"|edited_keys|edited_track'
    editor_edit "{\"base_scene\": \"$M/manoir/characters/PIGEON__9905ec6e/b1a673e26a05/actors/iPigeonPP1_Manoir1__41c9df7abf.tscn\", \"folder\": \"res://overrides/animation-morph/pigeon-morph\", \"save_as\": \"res://overrides/animation-morph/pigeon-morph/Pigeon_morph_user.tscn\", \"group_node\": \"Channels/channel_29/exact_4\", \"library\": \"morph\", \"clip\": \"state_13\", \"blend_track\": \"auto\", \"exaggerate\": 1.4, \"tint\": [0.5, 1.0, 0.5]}" | grep -E '"ok"|edited_keys|edited_track'
    headless overrides --adopt | grep '^overrides adopt' ;;
  override-demo)
    # Regeneration against the USER-owned overrides: same inputs, the tween
    # alternate withdrawn, an invalidating correlation change, and back. After every
    # step: user bytes, the generator's verdict and the applied effect in a fresh process.
    D="$OUT/override-demo"; mkdir -p "$D"
    hashes() { (cd "$PROJECT" && find "$1" -type f ! -name 'override-status.json' ! -name 'manifest.json' -print0 | sort -z | xargs -0 sha256sum); }
    observe() {
      local tag="$1"
      hashes overrides > "$D/user-$tag.sha256"; hashes modern > "$D/generated-$tag.sha256"
      SPIKE_LOG="overrides-$tag" headless overrides --check --tag "$tag" | grep -E 'overrides check|INCOMPATIBLE' || true
      for scene in "$PROJECT"/overrides/animation-morph/*/*_user.tscn; do
        who="$(basename "$(dirname "$scene")")"
        SPIKE_RESOLUTION=640x480 SPIKE_LOG="override-effect-$tag" rendered override_effect --scene "res://overrides/animation-morph/$who/$(basename "$scene")" \
          --tag "$tag-$who" --shot "$OUT/renders/override/$tag-$who.png" >/dev/null 2>&1 || true
      done
      if cmp -s "$D/user-baseline.sha256" "$D/user-$tag.sha256"; then echo "  user files: byte-identical to baseline"; else echo "  USER FILES CHANGED"; fi
      if cmp -s "$D/generated-baseline.sha256" "$D/generated-$tag.sha256"; then echo "  generated files: byte-identical to baseline"; else echo "  generated files: $(diff "$D/generated-baseline.sha256" "$D/generated-$tag.sha256" | grep -c '^[<>]') hash lines differ from baseline"; fi
    }
    echo "== baseline"; observe baseline
    echo "== regenerate, same inputs"
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-regen-same headless convert $(rig_args) | grep 'convert:'; observe regen-same
    echo "== regenerate with the tween alternate withdrawn (stepped morph only)"
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-regen-changed headless convert $(rig_args) --modes morph --tag changed | grep 'convert:'; observe regen-changed
    echo "== regenerate after a correlation change that removes a shape the crow override uses"
    # shellcheck disable=SC2046
    python3 "$SPIKE/tools/correlate.py" "$PROJECT/report/inventory.json" "$PROJECT/report/correlation.json" $(rete_args) --drop-slot 'level:/families/48:5' >/dev/null
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-invalidated headless convert $(rig_args) --tag invalidated | grep 'convert:'; observe invalidated
    echo "== regenerate with the original correlation again"
    # shellcheck disable=SC2046
    python3 "$SPIKE/tools/correlate.py" "$PROJECT/report/inventory.json" "$PROJECT/report/correlation.json" $(rete_args) >/dev/null
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-restored headless convert $(rig_args) | grep 'convert:'; observe restored ;;
  check-base)
    python3 - "$PROJECT" <<'PY'
import hashlib, json, sys
project = sys.argv[1]
expected = json.load(open(project + "/report/classic-base.sha256.json"))
bad = [p for p, h in expected.items() if hashlib.sha256(open(project + "/" + p, "rb").read()).hexdigest() != h]
print(json.dumps({"classic_base_files_checked": len(expected), "changed": len(bad), "examples": bad[:5]}))
sys.exit(1 if bad else 0)
PY
    ;;
  diagnose)
    # Ledger of every mesh change: class, and tweened or stepped with the reason.
    #   run.sh diagnose                      the whole tested data
    #   run.sh diagnose --rig KEY --clip state_N   one clip, pair by pair
    python3 "$SPIKE/tools/diagnose.py" "$PROJECT/report/inventory.json" "$PROJECT/report/correlation.json" "$@" ;;
  summary)
    python3 "$SPIKE/tools/summarize.py" "$PROJECT" ;;
  headless|rendered)
    name="$1"; shift
    "$step" "$name" "$@" ;;
  preview)
    sync_scripts
    godot --path "$PROJECT" --log-file "$OUT/logs/preview.log" res://spike/preview.tscn -- "$@" ;;
  preview-demo)
    sync_scripts
    env -u DISPLAY -u WAYLAND_DISPLAY timeout "${SPIKE_TIMEOUT:-300}" xvfb-run -a -s '-screen 0 1280x800x24' \
      godot --path "$PROJECT" --audio-driver Dummy --resolution 800x600 --log-file "$OUT/logs/${SPIKE_LOG:-preview-demo}.log" \
      res://spike/preview.tscn -- "$@" ;;
  *)
    sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
    exit 2 ;;
esac
