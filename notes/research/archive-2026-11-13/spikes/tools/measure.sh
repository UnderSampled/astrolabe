#!/bin/bash
# Alternating GDScript / C# exported-release runs of the wolves route.
cd /home/stephen/Projects/astrolabe/.spikes
OUT=runs/measure; mkdir -p $OUT
GODOT=$HOME/.local/opt/godot-4.7.2-mono/Godot_v4.7.2-stable_mono_linux_x86_64/Godot_v4.7.2-stable_mono_linux.x86_64
declare -A PROJ=([gd]=csharp-backend/godot [cs]=godot-cs)
quiet() {  # no other Godot/gamescope processes for 15 s
  local ok=0
  for i in $(seq 1 720); do
    if pgrep -f "godot --path|gamescope|Godot_v4.7.2-stable_mono_linux.x86_64 --headless --path|astrolabe port" >/dev/null; then ok=0; else ok=$((ok+1)); fi
    [ $ok -ge 15 ] && return 0
    sleep 1
  done
  return 1
}
for run in 1 2 3; do
  for backend in gd cs; do
    quiet_short=$(pgrep -fc "godot --path"); echo "other godot procs at start: $quiet_short"
    x=$OUT/xdg-$backend-$run; rm -rf $x; mkdir -p $x
    echo "== $backend run $run $(date +%T) load $(cut -d' ' -f1 /proc/loadavg)"
    ( while true; do pgrep -f "godot --path|gamescope|astrolabe port" >/dev/null && echo busy > $OUT/busy-$backend-$run; sleep 1; done ) & SAMPLER=$!
    ASTROLABE_PERF=1 XDG_DATA_HOME=$PWD/$x XDG_CONFIG_HOME=$PWD/$x XDG_CACHE_HOME=$PWD/$x timeout 300 \
      $GODOT --headless --path ${PROJ[$backend]} --audio-driver Dummy --script res://tests/route_bot.gd -- \
      $PWD/wolves.json $PWD/$OUT/out-$backend-$run.json > $OUT/$backend-$run.log 2>&1
    rc=$?; kill $SAMPLER 2>/dev/null
    echo "exit $rc contaminated=$([ -f $OUT/busy-$backend-$run ] && echo yes || echo no) $(grep -E '^(WARMUP|LOADTIME)' $OUT/$backend-$run.log | tr '\n' ' ')"
  done
done
echo DONE
