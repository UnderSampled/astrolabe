#!/usr/bin/env python3
"""Enter each converted level through the developer start and see what happens.

For every level in the project (or the LEVEL names given) this launches the real
game headless with ASTROLABE_START_LEVEL, waits for the session to become
playable, lets it run SECONDS of game time with stand-in collect mode on, and
records the smoke check's SMOKE_REPORT, script errors and stand-ins reached.
It is a load check: a level that passes loads and starts its AI. It says nothing
about whether the level can be played through.

usage: level_smoke.py [--jobs N] [--seconds S] [--out DIR] [--rendered] [LEVEL ...]

Writes OUT/<level>.log, OUT/<level>.stand-ins.json and OUT/smoke.json (default
OUT is output/level-smoke). Each run has its own user data directory.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
ERROR = re.compile(r'^(SCRIPT ERROR|ERROR): (.*)$', re.M)


def smoke(level, arguments):
    out = arguments.out
    home = out/'xdg'/level
    shutil.rmtree(home, ignore_errors=True)
    home.mkdir(parents=True)
    stand_ins = out/f'{level}.stand-ins.json'
    stand_ins.unlink(missing_ok=True)
    environment = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home),
                       ASTROLABE_SMOKE='new', ASTROLABE_START_LEVEL=level,
                       ASTROLABE_SMOKE_SECONDS=str(arguments.seconds),
                       ASTROLABE_SMOKE_TIMEOUT_MS=str(arguments.load_timeout*1000),
                       ASTROLABE_STRICT_STAND_INS='collect', ASTROLABE_STAND_IN_REPORT=str(stand_ins))
    command = ['godot', '--path', str(root/'godot'), '--audio-driver', 'Dummy']
    if arguments.rendered:
        for name in ('DISPLAY', 'WAYLAND_DISPLAY'):
            environment.pop(name, None)
        command = ['xvfb-run', '-a', '-s', '-screen 0 1024x768x24', *command, '--resolution', '1024x768']
    else:
        command.append('--headless')
    log = out/f'{level}.log'
    limit = arguments.load_timeout + arguments.seconds*arguments.slowdown + 60
    with log.open('wb') as output:
        try:
            code = subprocess.run(command, env=environment, stdout=output, stderr=subprocess.STDOUT,
                                  timeout=limit, start_new_session=True).returncode
        except subprocess.TimeoutExpired:
            code = None
    shutil.rmtree(home, ignore_errors=True)
    text = log.read_text(errors='replace')
    row = {'level': level, 'exit': code, 'playable': 'SMOKE playable' in text}
    found = re.search(r'^SMOKE_REPORT (.*)$', text, re.M)
    if found:
        row['report'] = json.loads(found.group(1))
    errors = {}
    for kind, message in ERROR.findall(text):
        key = f'{kind}: {message[:160]}'
        errors[key] = errors.get(key, 0) + 1
    row['errors'] = sum(errors.values())
    row['error_kinds'] = sorted(errors.items(), key=lambda item: -item[1])[:12]
    if stand_ins.is_file():
        sites = json.loads(stand_ins.read_text()).get('sites', [])
        ids = {}
        for site in sites:
            ids[site['id']] = ids.get(site['id'], 0) + int(site.get('hits', 1))
        row['stand_in_sites'] = len(sites)
        row['stand_in_ids'] = dict(sorted(ids.items(), key=lambda item: -item[1]))
    main = row.get('report', {}).get('main_actor', {})
    status = 'no load' if not row['playable'] else 'starts' if main.get('brain_running') and not main.get('brain_failure') else 'main actor stopped'
    row['status'] = status
    print(f'{level:10} {status:18} errors {row["errors"]:4} brains failed {row.get("report", {}).get("brains_failed", "-")}', flush=True)
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('levels', nargs='*')
    parser.add_argument('--jobs', type=int, default=6)
    parser.add_argument('--seconds', type=float, default=10.0, help='game time to run after the level is playable')
    parser.add_argument('--load-timeout', type=int, default=180, help='seconds allowed to become playable')
    parser.add_argument('--slowdown', type=int, default=12, help='wall seconds allowed per game second')
    parser.add_argument('--out', type=Path, default=root/'output/level-smoke')
    parser.add_argument('--rendered', action='store_true', help='render on a private Xvfb display instead of headless')
    arguments = parser.parse_args()
    # Godot gets these paths in its environment, whatever its working directory.
    arguments.out = arguments.out.resolve()
    manifest = json.loads((root/'godot/generated/astrolabe-manifest.json').read_text())
    converted = sorted(name for name in manifest['selections']
                       if (root/'godot/generated/hype/levels'/name/'level.tscn').is_file())
    levels = [level.lower() for level in arguments.levels] or converted
    missing = sorted(set(levels) - set(converted))
    if missing:
        sys.exit(f'not converted in godot/: {missing}')
    arguments.out.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=max(1, arguments.jobs)) as pool:
        rows = list(pool.map(lambda level: smoke(level, arguments), levels))
    summary = arguments.out/'smoke.json'
    known = {row['level']: row for row in json.loads(summary.read_text())['levels']} if summary.is_file() else {}
    commit = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'], cwd=root, capture_output=True, text=True).stdout.strip()
    for row in rows:
        row['commit'] = commit
        known[row['level']] = row
    summary.write_text(json.dumps({'seconds': arguments.seconds, 'rendered': arguments.rendered,
                                   'levels': [known[name] for name in sorted(known)]}, indent=1) + '\n')
    started = sum(row['status'] == 'starts' for row in rows)
    print(f'{started} of {len(rows)} start; {summary}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
