#!/usr/bin/env bash
# Driver for the animation-morph spike. Every step reads ACCEPTED converted
# assets and writes only under the ignored output/spikes/animation-morph/.
#
#   spikes/001-animation-morph/run.sh <step> [args]
#
# Steps: setup rete scan correlate facts convert verify render preview ...
# (see the README for the full list and what each one proves).
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SPIKE="$REPO/spikes/001-animation-morph"
OUT="$REPO/output/spikes/animation-morph"
PROJECT="$OUT/project"
LEVELS="${SPIKE_LEVELS:-manoir brigand}"
# shellcheck disable=SC1090
. "$HOME/.local/share/astrolabe-dev/env.sh" >/dev/null 2>&1
cd "$REPO"
mkdir -p "$OUT/logs" "$OUT/xdg"
export XDG_DATA_HOME="$OUT/xdg/data" XDG_CONFIG_HOME="$OUT/xdg/config" XDG_CACHE_HOME="$OUT/xdg/cache"

level_args() { for level in $LEVELS; do printf -- '--level %s ' "$level"; done; }
rete_args() { for level in $LEVELS; do printf -- '--rete %s=%s ' "$level" "$OUT/rete/$level"; done; }

sync_scripts() {
  mkdir -p "$PROJECT/spike"
  (cd "$SPIKE/godot" && find . -type f \( -name '*.gd' -o -name '*.tscn' -o -name '*.tres' -o -name '*.gdshader' \) -print0 \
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

step="${1:-}"; shift || true
case "$step" in
  setup)
    # shellcheck disable=SC2046
    python3 "$SPIKE/tools/setup_preview.py" "$REPO/godot" "$PROJECT" $(level_args) --spike "$SPIKE/godot" ;;
  rete)
    # Source models with their ORIGINAL point/UV indices, from the accepted binary.
    BIN="$OUT/astrolabe-8ec8bcc.bin"
    [ -x "$BIN" ] || { echo "missing accepted converter copy $BIN" >&2; exit 1; }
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
  facts)
    rendered engine_facts --out res://report/engine-facts.json ;;
  headless|rendered)
    name="$1"; shift
    "$step" "$name" "$@" ;;
  preview)
    # Interactive (needs a display):  run.sh preview --rig <key>
    # Scripted proof under Xvfb:      run.sh preview-demo --rig <key> --demo 6 --out <dir>
    sync_scripts
    godot --path "$PROJECT" --log-file "$OUT/logs/preview.log" res://spike/preview.tscn -- "$@" ;;
  preview-demo)
    sync_scripts
    env -u DISPLAY -u WAYLAND_DISPLAY timeout "${SPIKE_TIMEOUT:-300}" xvfb-run -a -s '-screen 0 1280x800x24' \
      godot --path "$PROJECT" --audio-driver Dummy --resolution 800x600 --log-file "$OUT/logs/${SPIKE_LOG:-preview-demo}.log" \
      res://spike/preview.tscn -- "$@" ;;
  *)
    echo "usage: run.sh {setup|rete|scan|correlate|facts|headless <script> ...|rendered <script> ...}" >&2
    exit 2 ;;
esac
