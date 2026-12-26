"""Turns results.txt from scripts/test-simulator.sh into pass or fail."""
import json, sys

failed = seen = 0
for line in open(sys.argv[1], encoding="utf-8"):
    kind, _, text = line.strip().partition(" ")
    if kind == "NOTE":
        print("note", text)
        continue
    try:
        r = json.loads(text)
    except ValueError:
        print("FAIL unreadable:", line[:200])
        failed += 1
        continue
    seen += 1
    name = r.get("case", "?")
    result = r.get("result") or {}
    if r.get("shown"):
        ok = True
    elif name.startswith("off-"):
        ok = result.get("muted") is False
    else:
        checks = result.get("pass") or {}
        ok = bool(checks) and all(checks.values())
    failed += not ok
    print("ok  " if ok else "FAIL", name, "" if ok else json.dumps(r))
print(f"{seen} results, {failed} failed")
sys.exit(failed > 0 or seen == 0)
