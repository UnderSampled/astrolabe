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
#   cases           correlation negative/edge cases (synthetic)
#   facts           measured Godot 4.7.2 facts the converter relies on (rendered)
#   convert         generate morph meshes, alternate libraries, inherited actor scenes
#   guard-test      the converter refuses a plan that mislabels a UV-animated pair
# Proof:
#   verify          stepped morph == classic, every clip/frame/between frames/runtime advance
#   verify-tween    opt-in tween: source frames, between frames, loop boundary, playback identity
#   render          rendered comparison frames + pixel statistics (lit and unshaded), videos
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

encode() {  # <frames dir> <fps>
  ffmpeg -loglevel error -y -framerate "$2" -i "$1/frame_%04d.png" -c:v libx264 -pix_fmt yuv420p -crf 14 -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" "$1.mp4"
  ffmpeg -loglevel error -y -framerate "$2" -i "$1/frame_%04d.png" -vf "fps=$(( $2 > 25 ? 25 : $2 )),split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse" -loop 0 "$1.gif"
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
  guard-test)
    python3 - "$PROJECT" <<'PY'
import json, sys
project = sys.argv[1]
plan = json.load(open(project + "/report/correlation.json"))
rig = next(r for r in plan["rigs"] if r["key"] == "cee54f19b2e1cf4b")
close = next(g for g in rig["groups"] if g["kind"] == "close" and any(s["relation"] == "uv_animated" for s in g["shapes"]))
fake = dict(close, kind="exact", id="exact_" + close["id"].split("_")[1], shapes=[s for s in close["shapes"] if s["relation"] == "uv_animated"][:1])
rig["groups"] = [fake]
plan["rigs"] = [rig]
json.dump(plan, open(project + "/report/correlation-tampered.json", "w"))
print("tampered plan: %s shape %s declared exact (really %s, %.1f texels UV drift)" % (fake["id"], fake["shapes"][0]["name"], close["shapes"][0]["relation"], fake["shapes"][0]["uv_max_texels"]))
PY
    sync_scripts
    cp "$PROJECT/modern/animation-morph/manifest.json" "$OUT/logs/manifest-before-guard.json"
    if SPIKE_LOG=convert-guard headless convert --rig cee54f19b2e1cf4b --correlation res://report/correlation-tampered.json --report res://report/convert-tampered.json >/dev/null 2>&1; then
      echo "GUARD FAILED: tampered plan was converted"; exit 1
    fi
    grep -o 'convert: [^"]*exact group differs[^"]*' "$OUT/logs/convert-guard.log" | head -1 | cut -c1-220
    cmp -s "$PROJECT/modern/animation-morph/manifest.json" "$OUT/logs/manifest-before-guard.json" && echo "guard ok: conversion refused, manifest untouched" ;;
  verify)
    for key in "${RIG_KEYS[@]}"; do SPIKE_LOG="verify-$key" SPIKE_TIMEOUT=3000 headless verify --rig "$key" | grep '^verify '; done ;;
  verify-tween)
    for key in "${RIG_KEYS[@]}"; do SPIKE_LOG="verify-tween-$key" SPIKE_TIMEOUT=3000 headless verify_tween --rig "$key" | grep '^verify_tween '; done ;;
  render)
    # Three panels (original | morph stepped | morph tweened), lit frames + unshaded
    # statistics, then a slow-motion original-vs-tweened pair. Frames -> mp4/gif.
    for i in "${!RIG_KEYS[@]}"; do
      name="${RIG_NAMES[$i]}"; key="${RIG_KEYS[$i]}"; view=(--focus "${RIG_FOCUS[$i]}" --zoom "${RIG_ZOOM[$i]}")
      SPIKE_LOG="render-$name" rendered render --rig "$key" --out "$OUT/renders/$name" --substeps 4 --size 384 "${view[@]}" | grep '^render '
      SPIKE_LOG="render-$name-unshaded" rendered render --rig "$key" --out "$OUT/renders/$name" --substeps 4 --size 384 "${view[@]}" --unshaded --no-frames | grep '^render '
      SPIKE_RESOLUTION=960x508 SPIKE_LOG="render-$name-tween" rendered render --rig "$key" --out "$OUT/renders/$name-faithful-vs-tweened" \
        --panels classic,smooth --substeps 8 --size 480 "${view[@]}" >/dev/null
      fps="$(python3 -c "import json,glob,sys; print(int([json.load(open(g)) for g in sorted(glob.glob(sys.argv[1])) if 'unshaded' not in g and 'experiment' not in g][-1]['fps']))" "$PROJECT/report/render-$key-*.json")"
      encode "$OUT/renders/$name" $((fps * 4)); encode "$OUT/renders/$name-faithful-vs-tweened" $((fps * 2))
    done ;;
  controls)
    for i in "${!RIG_KEYS[@]}"; do
      sync_scripts
      env -u DISPLAY -u WAYLAND_DISPLAY timeout 300 xvfb-run -a -s '-screen 0 1280x800x24' godot --path "$PROJECT" --audio-driver Dummy --resolution 800x600 \
        --log-file "$OUT/logs/preview-demo-${RIG_NAMES[$i]}.log" res://spike/preview.tscn -- --rig "${RIG_KEYS[$i]}" --demo 8 --out "$OUT/renders/controls-${RIG_NAMES[$i]}" | grep '^preview demo'
    done ;;
  cost)
    for key in a6c988d014633c1f 6b4c8190b4de5682; do for what in classic alternate; do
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
    M=res://modern/animation-morph/levels
    editor_edit "{\"base_scene\": \"$M/brigand/characters/py__9be4a22f/06ed3fde26b1/actors/iCorbeau1_Brigand1__e7f5a32c9a.tscn\", \"folder\": \"res://overrides/animation-morph/crow\", \"save_as\": \"res://overrides/animation-morph/crow/Corbeau_user.tscn\", \"group_node\": \"Channels/channel_2/exact_1\", \"clip\": \"state_0\", \"blend_track\": \"Channels/channel_2/exact_1:slot_5\", \"exaggerate\": 1.3, \"tint\": [1.0, 0.5, 0.5]}" | grep -E '"ok"|edited_keys'
    editor_edit "{\"base_scene\": \"$M/manoir/characters/PIGEON__9905ec6e/b1a673e26a05/actors/iPigeonPP1_Manoir1__41c9df7abf.tscn\", \"folder\": \"res://overrides/animation-morph/pigeon\", \"save_as\": \"res://overrides/animation-morph/pigeon/Pigeon_user.tscn\", \"group_node\": \"Channels/channel_29/exact_4\", \"clip\": \"state_13\", \"blend_track\": \"Channels/channel_29/exact_4:slot_8\", \"exaggerate\": 1.4, \"tint\": [0.5, 1.0, 0.5]}" | grep -E '"ok"|edited_keys'
    headless overrides --adopt | grep '^overrides adopt' ;;
  override-demo)
    # Regeneration against the two USER-owned overrides: same inputs, changed
    # generator output, an invalidating correlation change, and back. After every
    # step: user bytes, the generator's verdict and the applied effect in a fresh process.
    D="$OUT/override-demo"; mkdir -p "$D"
    hashes() { (cd "$PROJECT" && find "$1" -type f ! -name 'override-status.json' ! -name 'manifest.json' ! -path '*/edit-test/*' -print0 | sort -z | xargs -0 sha256sum); }
    observe() {
      local tag="$1"
      hashes overrides > "$D/user-$tag.sha256"; hashes modern > "$D/generated-$tag.sha256"
      SPIKE_LOG="overrides-$tag" headless overrides --check --tag "$tag" | grep -E 'overrides check|INCOMPATIBLE' || true
      for who in crow/Corbeau_user pigeon/Pigeon_user; do
        SPIKE_RESOLUTION=640x480 SPIKE_LOG="override-effect-$tag" rendered override_effect --scene "res://overrides/animation-morph/$who.tscn" \
          --tag "$tag-${who%%/*}" --shot "$OUT/renders/override/$tag-${who%%/*}.png" >/dev/null 2>&1 || true
      done
      if cmp -s "$D/user-baseline.sha256" "$D/user-$tag.sha256"; then echo "  user files: byte-identical to baseline"; else echo "  USER FILES CHANGED"; fi
      if cmp -s "$D/generated-baseline.sha256" "$D/generated-$tag.sha256"; then echo "  generated files: byte-identical to baseline"; else echo "  generated files: $(diff "$D/generated-baseline.sha256" "$D/generated-$tag.sha256" | grep -c '^[<>]') hash lines differ from baseline"; fi
    }
    echo "== baseline"; observe baseline
    echo "== regenerate, same inputs"
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-regen-same headless convert $(rig_args) | grep 'convert:'; observe regen-same
    echo "== regenerate, generator output changed (tolerance-admitted close groups added)"
    # shellcheck disable=SC2046
    SPIKE_LOG=convert-regen-changed headless convert $(rig_args) --include-close --tag changed | grep 'convert:'; observe regen-changed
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
