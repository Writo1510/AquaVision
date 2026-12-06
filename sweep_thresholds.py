"""Replay your saved test results with different decision thresholds. Instant: no photos, no server, no re-running.

Run from your project folder, pointing at the database the tests were saved in:
    python sweep_thresholds.py --db data\\test.db

It re-decides every VERIFIED detection (the ones run_tests.ps1 verified) using the stored probabilities,
for many combinations of HIGH_CONF / LOW_CONF / SPECIES_MARGIN, and shows what each would have scored.
"""
import argparse
import itertools
import json
import re
import sqlite3
import sys
from collections import defaultdict
from pathlib import Path

OTHER = "other_marine_organism"


def read_current():
    """Current HIGH_CONF / LOW_CONF / SPECIES_MARGIN from app/config.py (falls back to the defaults)."""
    vals = {"HIGH_CONF": 0.70, "LOW_CONF": 0.35, "SPECIES_MARGIN": 0.25}
    p = Path("app/config.py")
    if p.exists():
        text = p.read_text(encoding="utf-8")
        for k in vals:
            m = re.search(rf'"{k}",\s*"([0-9.]+)"', text)
            if m:
                vals[k] = float(m.group(1))
    return vals["HIGH_CONF"], vals["LOW_CONF"], vals["SPECIES_MARGIN"]


def load_groups():
    p = Path("models/merge_groups.json")
    groups = json.loads(p.read_text(encoding="utf-8-sig")) if p.exists() else {}
    return {m: g for g, ms in groups.items() for m in ms}


def genus(label):
    return label.split()[0]


def decide(cands, high, low, margin, gmargin=0.25, gmass=0.50):
    """Same logic as the backend's decision step."""
    l1, p1 = cands[0]
    l2, p2 = cands[1] if len(cands) > 1 else (None, 0.0)
    if l1 == OTHER or p1 < low:
        return "other_marine_organism", l1
    same_genus = l2 is not None and l2 != OTHER and genus(l1) == genus(l2)
    if same_genus and (p1 - p2) < gmargin and (p1 + p2) >= gmass:
        return "genus_level", l1
    if p1 >= high and (p1 - p2) >= margin:
        return "species", l1
    return "low_confidence", l1


def outcome(status, top1, truth):
    other_truth = truth == OTHER
    if status == "species":
        return "correct" if top1 == truth else ("false_id" if other_truth else "wrong_species")
    if status == "genus_level":
        return "genus_ok" if (not other_truth and genus(top1) == genus(truth)) else "genus_wrong"
    if status == "other_marine_organism":
        return "correct" if other_truth else "missed"
    if other_truth:
        return "uncertain_ok"
    return "uncertain_ok" if top1 == truth else "uncertain_wrong"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", default="data/test.db")
    ap.add_argument("--min-ok", type=float, default=0.80, help="smallest correct-or-cautious rate you will accept")
    a = ap.parse_args()
    if not Path(a.db).exists():
        sys.exit(f"{a.db} not found. Use --db with the database the test run saved into.")

    to_group = load_groups()
    canon = lambda x: to_group.get(x, x)
    con = sqlite3.connect(a.db)
    rows = con.execute("SELECT candidates, verified_label FROM detections WHERE verified_label IS NOT NULL").fetchall()
    items = []
    for cands_json, truth in rows:
        agg = defaultdict(float)
        for c in json.loads(cands_json):
            agg[canon(c["species"])] += c["probability"]
        items.append((sorted(agg.items(), key=lambda kv: -kv[1]), canon(truth)))
    if not items:
        sys.exit("No verified detections in that database yet. Run run_tests.ps1 first.")

    n_other = sum(t == OTHER for _, t in items)
    print(f"{len(items)} verified detections ({n_other} unsupported animals, {len(items) - n_other} supported species).\n")

    def evaluate(high, low, margin):
        c = defaultdict(int)
        for cands, truth in items:
            status, top1 = decide(cands, high, low, margin)
            o = outcome(status, top1, truth)
            c[o] += 1
            if truth == OTHER:
                c["o_correct"] += o == "correct"
                c["o_false"] += o == "false_id"
        n = len(items)
        good = c["correct"] + c["genus_ok"] + c["uncertain_ok"]
        serious = c["wrong_species"] + c["false_id"]
        return {"correct": c["correct"] / n, "ok": good / n, "serious": serious / n,
                "other_right": c["o_correct"] / n_other if n_other else 0.0,
                "other_false": c["o_false"] / n_other if n_other else 0.0}

    cur = read_current()
    results = []
    for high, low, margin in itertools.product(
            [x / 100 for x in range(50, 100, 5)], [x / 100 for x in range(20, 65, 5)], [0.10, 0.25, 0.40]):
        if low < high:
            m = evaluate(high, low, margin)
            m["score"] = m["correct"] + 0.5 * (m["ok"] - m["correct"]) - 2 * m["serious"]
            results.append(((high, low, margin), m))

    def line(tag, s, m):
        return (f"{tag:9s} HIGH_CONF={s[0]:.2f} LOW_CONF={s[1]:.2f} SPECIES_MARGIN={s[2]:.2f} | "
                f"exactly right {m['correct']:.1%} | right or cautious {m['ok']:.1%} | serious errors {m['serious']:.1%} | "
                f"unsupported: 'other' {m['other_right']:.1%}, falsely named {m['other_false']:.1%}")

    print(line("CURRENT", cur, evaluate(*cur)), "\n")
    print("Best balance (score = exactly right + 0.5 x cautious - 2 x serious errors):")
    for s, m in sorted(results, key=lambda r: -r[1]["score"])[:6]:
        print("  " + line("", s, m).strip())
    print(f"\nFewest serious errors while keeping right-or-cautious >= {a.min_ok:.0%}:")
    safe = [r for r in results if r[1]["ok"] >= a.min_ok]
    for s, m in sorted(safe, key=lambda r: (r[1]["serious"], -r[1]["correct"]))[:6]:
        print("  " + line("", s, m).strip())
    if not safe:
        print("  none: no setting reaches that level, so the model itself needs better data (see the advice).")
    print("\nPick a round, middle-of-the-road setting rather than the single best row: this is only a small test set.")


main()
