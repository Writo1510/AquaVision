# update_accuracy_report.ps1
# Makes /api/accuracy judge what the user was actually shown (so correctly saying "Other marine organism"
# for an unsupported species counts as correct). Only app\db.py changes; your old copy is saved first.
# Run from your project folder:
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\update_accuracy_report.ps1
$ErrorActionPreference = "Stop"
if (-not (Test-Path ".\app\db.py")) { throw "Run this from your project folder (the one containing the app folder)." }
if (-not (Select-String -Path ".\app\db.py" -Pattern "from . import merge" -Quiet)) {
    throw "Run apply_lionfish_merge.ps1 first: this update builds on it."
}

New-Item -ItemType Directory -Force -Path "backup_before_accuracy" | Out-Null
Copy-Item ".\app\db.py" ".\backup_before_accuracy\db.py" -Force

$content = @'
"""SQLite storage: observations, detections, and a small HTTP cache."""
import json
import sqlite3
import time
from collections import Counter, defaultdict
from contextlib import contextmanager
from typing import Optional

from . import merge
from .config import OTHER_LABEL, settings

MISS = object()  # cache sentinel (None is a legitimate cached value)

SCHEMA = """
CREATE TABLE IF NOT EXISTS observations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    image_file TEXT NOT NULL,
    width INTEGER, height INTEGER,
    latitude REAL, longitude REAL, location_source TEXT,
    observed_at TEXT,
    notes TEXT,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS detections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    observation_id INTEGER NOT NULL REFERENCES observations(id) ON DELETE CASCADE,
    box TEXT NOT NULL,
    detector_confidence REAL,
    status TEXT NOT NULL,
    label TEXT NOT NULL,
    top1_label TEXT,
    confidence REAL,
    candidates TEXT NOT NULL,
    verified_label TEXT,
    verified_by TEXT,
    verified_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_det_obs ON detections(observation_id);
CREATE INDEX IF NOT EXISTS idx_det_verified ON detections(verified_label);
CREATE TABLE IF NOT EXISTS cache (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    fetched_at REAL NOT NULL
);
"""


@contextmanager
def connect():
    conn = sqlite3.connect(settings.db_path)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db() -> None:
    with connect() as conn:
        conn.executescript(SCHEMA)


# ---------------------------------------------------------------- cache
def cache_get(key: str, max_age_s: float):
    with connect() as conn:
        row = conn.execute("SELECT value, fetched_at FROM cache WHERE key = ?", (key,)).fetchone()
    if row and time.time() - row["fetched_at"] < max_age_s:
        return json.loads(row["value"])
    return MISS


def cache_set(key: str, value) -> None:
    with connect() as conn:
        conn.execute(
            "INSERT OR REPLACE INTO cache (key, value, fetched_at) VALUES (?, ?, ?)",
            (key, json.dumps(value), time.time()),
        )


# ---------------------------------------------------------- observations
def save_observation(*, image_file, width, height, latitude, longitude,
                     location_source, observed_at, notes, detections) -> int:
    """Insert an observation plus its detections. Fills in `det.id` on each detection."""
    with connect() as conn:
        cur = conn.execute(
            """INSERT INTO observations
               (image_file, width, height, latitude, longitude, location_source, observed_at, notes)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
            (image_file, width, height, latitude, longitude, location_source, observed_at, notes),
        )
        obs_id = cur.lastrowid
        for d in detections:
            dcur = conn.execute(
                """INSERT INTO detections
                   (observation_id, box, detector_confidence, status, label, top1_label, confidence, candidates)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    obs_id, json.dumps(d.box), d.detector_confidence, d.status, d.label,
                    d.candidates[0].species if d.candidates else None, d.confidence,
                    json.dumps([cand.model_dump() for cand in d.candidates]),
                ),
            )
            d.id = dcur.lastrowid
    return obs_id


def _det(row) -> dict:
    d = dict(row)
    d["box"] = json.loads(d["box"])
    d["candidates"] = json.loads(d["candidates"])
    return d


def _obs(conn, row) -> dict:
    o = dict(row)
    o["image_url"] = f"/media/{o.pop('image_file')}"
    o["detections"] = [
        _det(r) for r in conn.execute(
            "SELECT * FROM detections WHERE observation_id = ? ORDER BY id", (o["id"],))
    ]
    return o


def list_observations(limit: int = 50, offset: int = 0, species: Optional[str] = None) -> list[dict]:
    where, params = "", []
    if species:
        names = merge.aliases(species)
        ph = ",".join("?" * len(names))
        where = ("WHERE EXISTS (SELECT 1 FROM detections d WHERE d.observation_id = o.id "
                 f"AND (d.top1_label IN ({ph}) OR d.verified_label IN ({ph})))")
        params += names + names
    with connect() as conn:
        rows = conn.execute(
            f"SELECT o.* FROM observations o {where} "
            "ORDER BY COALESCE(o.observed_at, o.created_at) DESC LIMIT ? OFFSET ?",
            (*params, limit, offset),
        ).fetchall()
        return [_obs(conn, r) for r in rows]


def get_observation(obs_id: int) -> Optional[dict]:
    with connect() as conn:
        row = conn.execute("SELECT * FROM observations WHERE id = ?", (obs_id,)).fetchone()
        return _obs(conn, row) if row else None


def delete_observation(obs_id: int) -> Optional[str]:
    """Delete and return the image filename (so the caller can remove the file), or None."""
    with connect() as conn:
        row = conn.execute("SELECT image_file FROM observations WHERE id = ?", (obs_id,)).fetchone()
        if not row:
            return None
        conn.execute("DELETE FROM observations WHERE id = ?", (obs_id,))
        return row["image_file"]


def observations_geojson() -> dict:
    with connect() as conn:
        rows = conn.execute(
            "SELECT * FROM observations WHERE latitude IS NOT NULL AND longitude IS NOT NULL").fetchall()
        features = []
        for r in rows:
            o = _obs(conn, r)
            features.append({
                "type": "Feature",
                "geometry": {"type": "Point", "coordinates": [o["longitude"], o["latitude"]]},
                "properties": {
                    "id": o["id"],
                    "observed_at": o["observed_at"],
                    "image_url": o["image_url"],
                    "labels": [d["verified_label"] or d["label"] for d in o["detections"]],
                },
            })
    return {"type": "FeatureCollection", "features": features}


# ------------------------------------------------------------- verification
def verify_detection(det_id: int, label: str, by: Optional[str]) -> bool:
    with connect() as conn:
        cur = conn.execute(
            "UPDATE detections SET verified_label = ?, verified_by = ?, verified_at = datetime('now') WHERE id = ?",
            (label, by, det_id),
        )
        return cur.rowcount > 0


CAUTIOUS_OK = {"genus_level_ok", "uncertain_ok", "uncertain_top_guess_right"}
SERIOUS_ERRORS = {"wrong_species", "false_id"}


def _outcome(status: str, top1: str, truth: str) -> str:
    """Judge what the USER was shown (the final answer), not just the model's raw top guess."""
    other_truth = truth == OTHER_LABEL
    if status == "species":
        if top1 == truth:
            return "correct"
        return "false_id" if other_truth else "wrong_species"       # named a species for an unsupported animal / the wrong one
    if status == "genus_level":
        same_genus = bool(top1) and top1.split()[0] == truth.split()[0]
        return "genus_level_ok" if (same_genus and not other_truth) else "genus_level_wrong"
    if status == "other_marine_organism":
        return "correct" if other_truth else "missed"               # said "other" but it was a supported species
    # low_confidence ("Possibly X")
    if other_truth:
        return "uncertain_ok"                                       # did not commit to a species for an unsupported animal
    return "uncertain_top_guess_right" if top1 == truth else "uncertain_top_guess_wrong"


def accuracy_report() -> dict:
    """Compare what the app told the user with the verified answers."""
    with connect() as conn:
        total = conn.execute("SELECT COUNT(*) FROM detections").fetchone()[0]
        rows = conn.execute(
            "SELECT status, label, top1_label, candidates, verified_label FROM detections "
            "WHERE verified_label IS NOT NULL").fetchall()
    n = len(rows)
    if n == 0:
        return {"total_detections": total, "verified_detections": 0,
                "message": "No verified observations yet."}

    outcomes: Counter = Counter()
    per = defaultdict(lambda: {"support": 0, "correct": 0, "cautious_ok": 0})
    mistakes: Counter = Counter()
    top1_ok = top3_ok = genus_ok = abstained = 0
    species_calls = species_calls_ok = 0

    for r in rows:
        truth = merge.canonical(r["verified_label"])
        pred = merge.canonical(r["top1_label"]) or ""
        cands: list[str] = []
        for c in json.loads(r["candidates"]):
            name = merge.canonical(c["species"])
            if name not in cands:
                cands.append(name)

        outcome = _outcome(r["status"], pred, truth)
        outcomes[outcome] += 1
        per[truth]["support"] += 1
        if outcome == "correct":
            per[truth]["correct"] += 1
        elif outcome in CAUTIOUS_OK:
            per[truth]["cautious_ok"] += 1
        else:
            mistakes[(r["label"], truth)] += 1

        if r["status"] in ("other_marine_organism", "low_confidence"):
            abstained += 1
        if r["status"] == "species":
            species_calls += 1
            species_calls_ok += int(pred == truth)

        # raw classifier ranking (ignores the thresholds / what the user saw)
        top1_ok += int(pred == truth)
        top3_ok += int(truth in cands[:3])
        genus_ok += int(bool(pred) and pred.split()[0] == truth.split()[0])

    correct = outcomes["correct"]
    cautious = sum(outcomes[k] for k in CAUTIOUS_OK)
    serious = sum(outcomes[k] for k in SERIOUS_ERRORS)

    return {
        "total_detections": total,
        "verified_detections": n,
        "note": "Small sample - treat these numbers as rough." if n < 30 else None,
        "final_answer": {
            "correct_rate": round(correct / n, 3),
            "correct_or_cautious_rate": round((correct + cautious) / n, 3),
            "serious_error_rate": round(serious / n, 3),
            "outcomes": dict(outcomes),
        },
        "accuracy_when_naming_a_species": round(species_calls_ok / species_calls, 3) if species_calls else None,
        "abstained": abstained,
        "model_raw": {
            "top1_accuracy": round(top1_ok / n, 3),
            "top3_accuracy": round(top3_ok / n, 3),
            "genus_accuracy": round(genus_ok / n, 3),
        },
        "per_class": {
            k: {**v, "recall": round(v["correct"] / v["support"], 3),
                "correct_or_cautious_rate": round((v["correct"] + v["cautious_ok"]) / v["support"], 3)}
            for k, v in per.items()
        },
        "top_mistakes": [
            {"app_said": said, "actually": actual, "count": c}
            for (said, actual), c in mistakes.most_common(10)
        ],
    }
'@
[System.IO.File]::WriteAllText((Join-Path (Get-Location).Path "app\db.py"), $content, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Updated app\db.py (old copy: backup_before_accuracy\db.py)"
Write-Host "Restart the server, then open http://127.0.0.1:8000/api/accuracy"
