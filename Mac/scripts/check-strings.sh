#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import json, re, subprocess, sys
from pathlib import Path

tables, problems = {}, []
def formats(text):
    return re.findall(r'%(?:[0-9]+\$)?[-+.0-9]*[ldiu@f%]+',text)

for path in sorted(Path('resources/ar.lproj').glob('*.strings')):
    parsed = subprocess.run(['plutil','-convert','json','-o','-',str(path)],stdout=subprocess.PIPE)
    if parsed.returncode:
        sys.exit(f'{path} failed to parse')
    table = tables[path.stem] = json.loads(parsed.stdout)
    for key, value in table.items():
        if not isinstance(value, str) or not value.strip():
            problems.append(f'{path}: empty translation for {key}')
        if formats(key) != formats(value):
            problems.append(f'{path}: format mismatch for {key}')

literal = r'"((?:[^"\\]|\\.)*)"'
call = re.compile(r'\bL\s*\(\s*'+literal+r'\s*,\s*'+literal+r'\s*(?=[,)])')
tokens = re.compile(literal + r'|[()\[\]{},]')
def argument_count(source, start):
    # Start after the key. Ignore commas in quoted strings and nested calls.
    depth = count = 0
    for token in tokens.finditer(source, start):
        char = token.group()
        if char in ('(', '[', '{'): depth += 1
        elif char in (')', ']', '}'):
            if not depth: return count
            depth -= 1
        elif char == ',' and not depth: count += 1

for path in sorted(Path('src/app').rglob('*.swift')):
    source = path.read_text()
    for match in re.finditer(r'\bL\s*\(', source):
        if source[max(0,match.start()-5):match.start()] == 'func ': continue
        where = f'{path}:{source.count(chr(10),0,match.start())+1}'
        used = call.match(source,match.start())
        if not used:
            problems.append(f'{where}: use literal table and key')
            continue
        table, raw = used.groups()
        key = json.loads('"'+raw+'"')
        if key not in tables.get(table, {}):
            problems.append(f'{where}: missing {table}.strings — {key}')
        if argument_count(source, used.end()) != len([f for f in formats(key) if f != '%%']):
            problems.append(f'{where}: wrong number of format arguments for {key}')
    for match in re.finditer(r'\b(?:Text|Button|Label|Toggle|Picker|TextField|SecureField|accessibilityLabel|accessibilityHint|help|navigationTitle)\(\s*"[^"]',source):
        problems.append(f'{path}:{source.count(chr(10),0,match.start())+1}: use L for UI text')
for path in sorted(Path('src/bridge').glob('*')):
    source = path.read_text()
    keys = re.findall(r'(?:ErrorText|Failure\(result,|KnownMessage\([^\n;]+?,)\s*\(?@"([^"]+)"',source)
    for prefixes in re.findall(r'NSString \*prefix in @\[(.*?)\]',source,re.S):
        keys.extend(re.findall(r'@"([^"]+)"',prefixes))
    for key in keys:
        if key not in tables.get('Errors', {}): problems.append(f'{path}: missing Errors.strings — {key}')
for key in ['NSAudioCaptureUsageDescription', 'CFBundleName', 'CFBundleDisplayName', 'Video or sound']:
    if key not in tables.get('InfoPlist', {}): problems.append(f'Missing InfoPlist.strings — {key}')
if problems:
    sys.exit('\n'.join(problems))
print(f'Arabic localization checked ({len(tables)} tables).')
PY
