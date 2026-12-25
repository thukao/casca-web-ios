"""Reads the reports the test page wrote: every check passed, and the second time it found the first."""
import json
import sys

bad = 0
for i, path in enumerate(sys.argv[1:]):
    with open(path, encoding="utf-8") as f:
        report = json.load(f)
    print(f"--- opening {i + 1}")
    for r in report["results"]:
        print("ok  " if r["ok"] else "FAIL", r["name"], r["detail"])
        bad += not r["ok"]
    if not report["done"] or report.get("again") is not (i > 0):
        print("FAIL the page did not finish, or did not know which opening it was")
        bad += 1
sys.exit(1 if bad else 0)
