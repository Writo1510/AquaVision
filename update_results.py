"""Refresh the Results table in README.md with your CURRENT model's numbers from the fixed test set.

Run from your project folder with the venv active, pointing at the database the test run was saved in:
    python update_results.py --db data\\test.db
It keeps the earlier rows and adds/updates one row for the current model between the RESULTS markers in README.md.
"""
import argparse
import os
import sys
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("--db", default="data/test.db")
ap.add_argument("--label", default="")
a = ap.parse_args()
if not Path(a.db).exists():
    sys.exit(f"{a.db} not found. Use --db with the database your fixed-test-set run was saved in.")
os.environ["DB_PATH"] = a.db
sys.path.insert(0, os.getcwd())
from app import db                       # noqa: E402
from app.config import settings          # noqa: E402

r = db.accuracy_report()
if not r.get("verified_detections"):
    sys.exit("No verified detections in that database yet. Run run_tests.ps1 on test_set_FIXED first.")
f, n = r["final_answer"], r["verified_detections"]
other = r["per_class"].get("other_marine_organism")
pc = lambda x: "n/a" if x is None else f"{x:.1%}"
label = a.label or f"**Current model**, HIGH {settings.high_conf:.2f} / LOW {settings.low_conf:.2f} (n={n})"
row = "| {} | {} | {} | {} | {} | {} |".format(
    label, pc(f["correct_rate"]), pc(f["correct_or_cautious_rate"]), pc(f["serious_error_rate"]),
    pc(other["recall"]) if other else "n/a",
    pc(f["outcomes"].get("false_id", 0) / other["support"]) if other else "n/a")

HISTORY = [
    "| Model 2, default thresholds (n=67) | n/a | 83.6% | 11.9% | 15.4% | n/a |",
    "| Model 2, tuned thresholds: HIGH 0.90 / LOW 0.60 (n=67) | 82.1% | 91.0% | 4.5% | 30.8% | 23.1% |",
]
header = ["| Model | Exactly right | Right or cautious | Serious errors | Unseen animals answered \"Other\" | Unseen animals wrongly named |",
          "|---|---|---|---|---|---|"]
table = "\n".join(header + HISTORY + [row])

readme = Path("README.md")
text = readme.read_text(encoding="utf-8") if readme.exists() else ""
start, end = "<!-- RESULTS:START -->", "<!-- RESULTS:END -->"
if start in text and end in text:
    new = text[:text.index(start) + len(start)] + "\n" + table + "\n" + text[text.index(end):]
    readme.write_text(new, encoding="utf-8")
    print("README.md results table updated.")
else:
    print("Markers not found in README.md; paste this table in yourself:\n")
print(table)
