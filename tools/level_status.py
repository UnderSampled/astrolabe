#!/usr/bin/env python3
"""Render docs/astrolabe/level-status.md: what each level of the game reaches.

Reads, and runs nothing:
  - the game's level directories (GAME/Gamedata/World/Levels);
  - output/levels/generation.json and port-<level>.err from tools/port_levels.py;
  - godot/generated/astrolabe-manifest.json (selections, stale marks);
  - output/level-smoke/smoke.json from tools/level_smoke.py;
  - the generated scripts' map changes and each level scene's entry markers.

usage: level_status.py [OUT_MD]
"""
import collections
import json
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
out = Path(sys.argv[1]) if len(sys.argv) > 1 else root/'docs/astrolabe/level-status.md'
levels_dir = root/'godot/generated/hype/levels'
CHANGE = re.compile(r'request_level_change\("([^"]*)", "([^"]*)", "([^"]*)"\)')
ENTRY = re.compile(r'^"([^"]+)": \[(.*)\],?$', re.M)


def load(path, default):
    return json.loads(path.read_text()) if path.is_file() else default


def name(value):
    """The runtime strips one trailing '~' from map and marker names."""
    return (value[:-1] if value.endswith('~') else value).lower()


def entries(level):
    """marker name -> number of actors carrying it, from the level scene's metadata."""
    scene = levels_dir/level/'level.tscn'
    if not scene.is_file():
        return None
    text = scene.read_text(errors='replace')
    start = text.find('metadata/source_actor_entries = {')
    if start < 0:
        return {}
    block = text[start:text.find('\n}', start)]
    return {key: body.count('NodePath(') for key, body in ENTRY.findall(block)}


def exits(level):
    """(destination, hype marker, camera marker) -> 'level' or 'fix' model source."""
    found = {}
    for script in sorted((levels_dir/level/'ai').rglob('*.gd')) if (levels_dir/level/'ai').is_dir() else []:
        source = 'fix' if '/fix/' in script.as_posix() else 'level'
        for destination, hype, camera in CHANGE.findall(script.read_text(errors='replace')):
            key = (name(destination), name(hype), name(camera))
            if found.get(key) != 'level':
                found[key] = source
    return found


game = sorted(entry.name.lower() for entry in (root/'disc/Gamedata/World/Levels').iterdir() if entry.is_dir())
generation = load(root/'output/levels/generation.json', {})
manifest = load(root/'godot/generated/astrolabe-manifest.json', {'selections': {}})
stale = set(manifest.get('stale', []))
smoke = {row['level']: row for row in load(root/'output/level-smoke/smoke.json', {'levels': []})['levels']}
markers = {level: entries(level) for level in game}
commits = sorted({row['commit'] for level, row in generation.items() if level in game})
head = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'], cwd=root, capture_output=True, text=True).stdout.strip()


def link_state(level):
    """Level-owned exits: (resolved, total, problems)."""
    problems = []
    own = [(key, source) for key, source in exits(level).items() if source == 'level' and key[0] != level]
    for (destination, hype, camera), _ in own:
        if destination not in game:
            problems.append(f'{destination}: not a level of the game')
            continue
        known = markers.get(destination)
        if known is None:
            problems.append(f'{destination}: not converted')
            continue
        for marker in (hype, camera):
            if marker and known.get(marker, 0) != 1:
                problems.append(f'{destination}: marker `{marker}` ' + ('missing' if marker not in known else 'ambiguous'))
    return len(own) - len({problem.split(':')[0] for problem in problems}), len(own), problems


def mark(value):
    return {True: 'yes', False: '**no**', None: '-'}[value]


lines = []
counts = collections.Counter()
problems_all = []
for level in game:
    record = generation.get(level)
    converts = None if record is None else record['exit'] == 0
    in_project = level in manifest.get('selections', {}) and markers[level] is not None
    # The converter fails a level whose Godot import or native build reports an error.
    imports = None if record is None else (converts and in_project and level not in stale)
    row = smoke.get(level)
    loads = None if row is None else bool(row['playable'])
    starts = None if row is None else row['status'] == 'starts' and row['errors'] == 0
    report = (row or {}).get('report', {})
    resolved, total, problems = link_state(level) if in_project else (0, 0, [])
    linked = None if not in_project else not problems
    problems_all += [(level, problem) for problem in problems]
    notes = []
    if level in stale:
        notes.append('stale: regenerate')
    if row is not None:
        if row['errors']:
            notes.append(f'{row["errors"]} errors')
        if report.get('brains_failed'):
            notes.append(f'{report["brains_failed"]} of {report.get("brains", "?")} Brains stopped')
        if row.get('stand_in_sites'):
            notes.append(f'{row["stand_in_sites"]} stand-in or guard sites reached')
        if row['status'] == 'main actor stopped':
            notes.append('main actor stopped: ' + str(report.get('main_actor', {}).get('brain_failure', ''))[:80])
    for key, value in (('converts', converts), ('imports', imports), ('loads', loads), ('starts', starts), ('linked', linked)):
        counts[key] += value is True
    lines.append(f'| {level} | {mark(converts)} | {mark(imports)} | {mark(loads)} | {mark(starts)} | '
                 f'{mark(linked)}{f" ({resolved}/{total})" if total else ""} | {"; ".join(notes)} |')

smoke_meta = load(root/'output/level-smoke/smoke.json', {})
smoke_commits = sorted({row.get('commit', '?') for row in smoke.values()})
text = f'''# Level status

Generated by `tools/level_status.py`; do not edit. Regenerate after
`tools/port_levels.py` and `tools/level_smoke.py`.

- **Converter build:** {', '.join(commits) if commits else 'no conversion record'}.
- **Load check build:** {', '.join(smoke_commits) if smoke_commits else 'not run'}; {smoke_meta.get('seconds', '-')} s of game time per level, {'rendered' if smoke_meta.get('rendered') else 'headless (no rendering, dummy audio)'}.
- **Document written at:** {head}.

## What the columns mean

Each column is a separate fact. A level is not supported because it loads.

| Column | Meaning | Evidence |
| --- | --- | --- |
| Converts | `astrolabe port` finished the level | `output/levels/generation.json` |
| Imports | Godot imported and built it without errors, and it is fresh in `godot/` | the same conversion, and the manifest |
| Loads | The real game session opened it through the developer start and reached player control | `tools/level_smoke.py` |
| Starts | It then ran with the main actor's Brain still running and no script or engine errors | the same run |
| Linked | Every map change in the level's own scripts names a converted level and markers that exist exactly once there | static, from the generated scripts and scenes |
| Played | A level checklist has been worked through in the port | [Manoir](manoir-checklist.md), [Brigand](brigand-checklist.md); none elsewhere |
| Compared | The level has been compared with the original | Manoir and the start of Brigand only (takes, Orrery) |

The developer start enters a level as the source's plain map change does: the
main actor at his authored placement, every Brain from its converted initial
state, nothing carried in from another level. Story state is therefore New
Game state, which is not how the original reaches most levels. "Starts" does
not show that enemies, events, exits or saves work.

## Totals

Of {len(game)} levels: {counts['converts']} convert, {counts['imports']} import, {counts['loads']} load, {counts['starts']} start, {counts['linked']} linked.
Played: 2 in part (Manoir, Brigand). Compared: Manoir, and Brigand's arrival.

## Levels

| Level | Converts | Imports | Loads | Starts | Linked | Notes |
| --- | --- | --- | --- | --- | --- | --- |
''' + '\n'.join(lines) + '\n'
if problems_all:
    text += '\n## Unresolved links\n\n| From | Problem |\n| --- | --- |\n'
    text += '\n'.join(f'| {level} | {problem} |' for level, problem in problems_all) + '\n'
errors = collections.Counter()
where = collections.defaultdict(set)
for level, row in smoke.items():
    for message, count in row.get('error_kinds', []):
        key = re.sub(r'\d+', 'N', message)[:150]
        errors[key] += count
        where[key].add(level)
if errors:
    text += '\n## Errors in the load check\n\n| Levels | Count | Message (numbers replaced by N) |\n| --- | --- | --- |\n'
    for key, count in sorted(errors.items(), key=lambda item: (-len(where[item[0]]), -item[1]))[:40]:
        text += f'| {len(where[key])} | {count} | {key.replace("|", "/")} |\n'
reached = collections.Counter()
reached_levels = collections.defaultdict(set)
for level, row in smoke.items():
    for ident, hits in row.get('stand_in_ids', {}).items():
        reached[ident] += hits
        reached_levels[ident].add(level)
if reached:
    text += '\n## Stand-ins and guards reached in the load check\n\n| Id | Levels | Hits |\n| --- | --- | --- |\n'
    for ident, hits in sorted(reached.items(), key=lambda item: (-len(reached_levels[item[0]]), -item[1]))[:40]:
        text += f'| `{ident}` | {len(reached_levels[ident])} | {hits} |\n'
out.write_text(text)
print(f'wrote {out}: ' + ', '.join(f'{key} {counts[key]}' for key in ('converts', 'imports', 'loads', 'starts', 'linked')))
