#!/usr/bin/env python3
"""Convert many levels into one Godot project, several at a time.

Each level stages in its own temporary project; the converter's publication lock
lets only one publish at a time, and the destination's import cache is refreshed
once at the end (ASTROLABE_DEFER_IMPORT). Every level therefore comes from one
converter binary, which is what docs/astrolabe/level-status.md and the full-game
AI inventory need.

usage: port_levels.py [--jobs N] [--game disc] [--project godot] [--out DIR]
                      [--ui] [LEVEL ...]

Without LEVEL names it converts every level directory of the game. --ui also
regenerates the menu, inventory and pause-menu scopes. OUT (default
output/levels) receives port-<level>.log (the converter's JSON report),
port-<level>.err, generation.json (the commit that last converted each level)
and results.tsv (level, exit status, seconds; last line "DONE <commit>", or
"DONE mixed:..." when levels come from different commits), the inputs of
tools/full_game_ai_sites.py and tools/full_game_ai_doc.py.

Do not run it while the project is open in the editor or a game is running.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys
import time

root = Path(__file__).resolve().parent.parent
UI_SCOPES = ('menu', 'inventory', 'pause-menu')


def game_levels(game):
    levels = game/'Gamedata/World/Levels'
    return sorted(entry.name.lower() for entry in levels.iterdir() if entry.is_dir())


def convert(binary, game, project, out, level, content, environment):
    name = level if content == 'scene' else content
    command = [str(binary), 'port', str(game), str(project), '--level', level]
    if content != 'scene':
        command += ['--content', content]
    started = time.monotonic()
    with (out/f'port-{name}.log').open('wb') as log, (out/f'port-{name}.err').open('wb') as errors:
        code = subprocess.run(command, cwd=root, env=environment, stdout=log, stderr=errors).returncode
    seconds = round(time.monotonic() - started)
    print(f'{"ok  " if code == 0 else "FAIL"} {name} {seconds}s', flush=True)
    return name, code, seconds


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('levels', nargs='*')
    parser.add_argument('--jobs', type=int, default=8)
    parser.add_argument('--game', type=Path, default=root/'disc')
    parser.add_argument('--project', type=Path, default=root/'godot')
    parser.add_argument('--out', type=Path, default=root/'output/levels')
    parser.add_argument('--ui', action='store_true', help='also regenerate menu, inventory and pause-menu')
    parser.add_argument('--godot', default='godot')
    parser.add_argument('--binary-commit', help='commit the release binary was built from, when the tree has changed since')
    arguments = parser.parse_args()
    binary = root/'target/release/astrolabe'
    if not binary.is_file():
        sys.exit('build first: cargo build --release --locked')
    known = game_levels(arguments.game)
    levels = [level.lower() for level in arguments.levels] or known
    unknown = sorted(set(levels) - set(known))
    if unknown:
        sys.exit(f'not levels of {arguments.game}: {unknown}')
    arguments.out.mkdir(parents=True, exist_ok=True)
    commit = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'], cwd=root, capture_output=True, text=True).stdout.strip()
    dirty = subprocess.run(['git', 'status', '--porcelain', '--', 'src', 'godot/addons', 'Cargo.lock'], cwd=root,
                           capture_output=True, text=True).stdout.strip()
    environment = dict(os.environ, ASTROLABE_DEFER_IMPORT='1')
    work = [(level, 'scene') for level in levels]
    if arguments.ui:
        work += [('manoir', scope) for scope in UI_SCOPES]
    started = time.monotonic()
    with ThreadPoolExecutor(max_workers=max(1, arguments.jobs)) as pool:
        results = list(pool.map(lambda item: convert(binary, arguments.game, arguments.project, arguments.out,
                                                     item[0], item[1], environment), work))
    # One import for everything just published.
    begun = time.monotonic()
    with (arguments.out/'import.log').open('wb') as log:
        imported = subprocess.run([arguments.godot, '--path', str(arguments.project), '--headless', '--import'],
                                  stdout=log, stderr=subprocess.STDOUT, timeout=3600).returncode
    print(f'{"ok  " if imported == 0 else "FAIL"} destination import {round(time.monotonic() - begun)}s', flush=True)
    # Levels this run did not touch keep the commit that last converted them, so
    # results.tsv only names one binary when every row really came from it.
    record = arguments.out/'generation.json'
    generation = json.loads(record.read_text()) if record.is_file() else {}
    binary_name = arguments.binary_commit or commit + ('-dirty' if dirty else '')
    for name, code, seconds in results:
        generation[name] = {'commit': binary_name, 'exit': code, 'seconds': seconds}
    record.write_text(json.dumps(generation, indent=1, sort_keys=True) + '\n')
    commits = sorted({row['commit'] for name, row in generation.items() if name not in UI_SCOPES})
    (arguments.out/'results.tsv').write_text(
        ''.join(f"{name}\t{row['exit']}\t{row['seconds']}\n" for name, row in sorted(generation.items())
                if name not in UI_SCOPES)
        + f"DONE {commits[0] if len(commits) == 1 else 'mixed:' + ','.join(commits)}\n")
    manifest = json.loads((arguments.project/'generated/astrolabe-manifest.json').read_text())
    failed = [name for name, code, _ in results if code != 0]
    print(f'{len(results) - len(failed)} of {len(results)} converted in {round(time.monotonic() - started)}s; '
          f'failed: {failed or "none"}; stale selections: {manifest.get("stale", []) or "none"}; '
          f'project now holds {sorted(manifest["selections"])}')
    return 1 if failed or imported != 0 else 0


if __name__ == '__main__':
    sys.exit(main())
