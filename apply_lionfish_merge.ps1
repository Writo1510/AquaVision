# apply_lionfish_merge.ps1
# Adds "merged class" support (both lionfish species reported as ONE class) to your existing backend.
# Run from your project folder (the one that contains the app\ folder):
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\apply_lionfish_merge.ps1
# Your current versions of the files are copied to backup_before_merge\ first.
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path ".\app\main.py")) { throw "Run this from your project folder (the one containing the app folder)." }

$backup = "backup_before_merge"
New-Item -ItemType Directory -Force -Path $backup | Out-Null

function Write-File([string]$RelPath, [string]$Content) {
    $full = Join-Path (Get-Location).Path $RelPath
    if (Test-Path $full) {
        $dest = Join-Path (Join-Path (Get-Location).Path $backup) $RelPath
        New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
        Copy-Item $full $dest -Force
    } else {
        New-Item -ItemType Directory -Force -Path (Split-Path $full -Parent) | Out-Null
    }
    [System.IO.File]::WriteAllText($full, $Content, $utf8NoBom)
    Write-Host "  updated $RelPath"
}

Write-Host "Applying the lionfish merge ..."

Write-File "app\merge.py" @'
"""Merge visually inseparable species into one 'complex' class.

Reads models/merge_groups.json (next to classifier.onnx), for example:
    { "Pterois volitans-miles complex": ["Pterois volitans", "Pterois miles"] }

Works in two situations:
  * old model that still outputs both species -> their probabilities are summed into the group label
  * retrained model that already outputs the group label -> nothing to merge, the file is still used
    to look up the member species (location checks, GBIF map points, verification).
"""
import json

from .config import settings

GROUPS: dict[str, list[str]] = {}
MEMBER_TO_GROUP: dict[str, str] = {}


def load() -> None:
    GROUPS.clear()
    MEMBER_TO_GROUP.clear()
    path = settings.classifier_path.parent / "merge_groups.json"
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        for group, members in data.items():
            GROUPS[group] = list(members)
            for member in members:
                MEMBER_TO_GROUP[member] = group


def canonical(label):
    """Group label for a member species; any other label is returned unchanged."""
    return MEMBER_TO_GROUP.get(label, label)


def members(label: str) -> list[str]:
    """Real species behind a label (a group's members, or just [label])."""
    return GROUPS.get(label, [label])


def aliases(label: str) -> list[str]:
    """Every label that should count as the same thing when filtering stored data."""
    return [label] + GROUPS[label] if label in GROUPS else [label]


load()
'@

Write-File "app\main.py" @'
"""Marine Species Detector & Classifier - FastAPI backend."""
import io
import uuid
from contextlib import asynccontextmanager
from datetime import datetime
from typing import Optional

import numpy as np
from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from PIL import Image, ImageOps

from . import db, merge
from .config import OTHER_LABEL, settings
from .exif import extract_exif
from .schemas import IdentifyResponse, VerifyRequest
from .services import knowledge, occurrences
from .services.pipeline import get_pipeline

settings.upload_dir.mkdir(parents=True, exist_ok=True)
settings.db_path.parent.mkdir(parents=True, exist_ok=True)


@asynccontextmanager
async def lifespan(app: FastAPI):
    db.init_db()
    get_pipeline()  # load ONNX models once at startup
    yield


app = FastAPI(title="Marine ID API", version="0.1.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware, allow_origins=settings.cors_origins,
    allow_methods=["*"], allow_headers=["*"],
)
app.mount("/media", StaticFiles(directory=settings.upload_dir), name="media")


# ------------------------------------------------------------------ helpers
def _norm_time(value: str) -> str:
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).isoformat()
    except ValueError:
        raise HTTPException(422, "observed_at must be an ISO date/time, e.g. 2026-11-20 or 2026-11-20T14:30:00")


def _supported_species() -> list[str]:
    return list(get_pipeline().classifier.supported)


def _require_supported(name: str) -> None:
    if name not in _supported_species():
        raise HTTPException(404, f"'{name}' is not a supported species.")


# ------------------------------------------------------------------- routes
@app.get("/health")
def health():
    p = get_pipeline()
    return {
        "status": "ok",
        "detector_loaded": p.detector.loaded,
        "classifier_loaded": p.classifier.loaded,
        "num_species": len(_supported_species()),
        "merged_groups": merge.GROUPS,
    }


@app.post("/api/identify", response_model=IdentifyResponse)
def identify(
    file: UploadFile = File(...),
    lat: Optional[float] = Form(None),
    lon: Optional[float] = Form(None),
    observed_at: Optional[str] = Form(None),
    notes: Optional[str] = Form(None),
    save: bool = Form(True),
):
    pipeline = get_pipeline()
    if not pipeline.classifier.loaded:
        raise HTTPException(503, "Classifier model not found. Put classifier.onnx and labels.json in /models.")

    if file.content_type not in settings.allowed_types:
        raise HTTPException(415, "Upload a JPEG, PNG or WebP image.")
    limit = settings.max_upload_mb * 1024 * 1024
    data = file.file.read(limit + 1)
    if len(data) > limit:
        raise HTTPException(413, f"Image larger than {settings.max_upload_mb} MB.")

    try:
        img = Image.open(io.BytesIO(data))
        img.load()
    except Exception:
        raise HTTPException(400, "Could not read that image file.")

    # Location / date: explicit user values win, EXIF is the fallback.
    exif_lat, exif_lon, exif_time = extract_exif(img)
    ext = {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp"}.get(img.format, ".jpg")

    if (lat is None) != (lon is None):
        raise HTTPException(422, "Provide both lat and lon, or neither.")
    if lat is not None and not (-90 <= lat <= 90 and -180 <= lon <= 180):
        raise HTTPException(422, "lat/lon out of range.")

    location_source = None
    if lat is not None:
        location_source = "user"
    elif exif_lat is not None:
        lat, lon, location_source = exif_lat, exif_lon, "exif"
    when = _norm_time(observed_at) if observed_at else exif_time

    img = ImageOps.exif_transpose(img).convert("RGB")
    rgb = np.array(img)
    height, width = rgb.shape[:2]

    quality, detections = pipeline.run(rgb, lat, lon)

    if not quality.usable:
        status, message = "unclear_image", "Image is too unclear to identify: " + ", ".join(quality.issues)
    elif not detections:
        status, message = "no_organism_found", "No marine organism detected in this image."
    else:
        status, message = "ok", None

    obs_id = image_url = None
    if save and status == "ok":
        filename = f"{uuid.uuid4().hex}{ext}"
        (settings.upload_dir / filename).write_bytes(data)
        obs_id = db.save_observation(
            image_file=filename, width=width, height=height, latitude=lat, longitude=lon,
            location_source=location_source, observed_at=when, notes=notes, detections=detections)
        image_url = f"/media/{filename}"

    return IdentifyResponse(
        image_status=status, message=message, observation_id=obs_id, image_url=image_url,
        width=width, height=height, quality=quality, detections=detections,
        latitude=lat, longitude=lon, location_source=location_source, observed_at=when)


# ------------------------------------------------------------- observations
@app.get("/api/observations")
def list_observations(limit: int = 50, offset: int = 0, species: Optional[str] = None):
    return db.list_observations(min(limit, 200), offset, species)


@app.get("/api/observations/geojson")   # must stay above /{obs_id}
def observations_geojson():
    return db.observations_geojson()


@app.get("/api/observations/{obs_id}")
def get_observation(obs_id: int):
    obs = db.get_observation(obs_id)
    if not obs:
        raise HTTPException(404, "Observation not found.")
    return obs


@app.delete("/api/observations/{obs_id}", status_code=204)
def delete_observation(obs_id: int):
    filename = db.delete_observation(obs_id)
    if filename is None:
        raise HTTPException(404, "Observation not found.")
    (settings.upload_dir / filename).unlink(missing_ok=True)


@app.patch("/api/detections/{det_id}/verify")
def verify_detection(det_id: int, body: VerifyRequest):
    label = body.verified_label.strip()
    if not label or len(label) > 120:
        raise HTTPException(422, "verified_label must be 1-120 characters.")
    label = merge.canonical(label)   # "Pterois miles" is stored as the merged lionfish class
    if not db.verify_detection(det_id, label, body.verified_by):
        raise HTTPException(404, "Detection not found.")
    return {"detection_id": det_id, "verified_label": label}


# ------------------------------------------------------------------ species
@app.get("/api/species")
def list_species():
    return [{"scientific_name": s, "common_name": knowledge.common_name(s)} for s in _supported_species()]


@app.get("/api/species/{name}")
def species_info(name: str):
    _require_supported(name)
    return knowledge.get_species_info(name)


@app.get("/api/species/{name}/occurrences")
def species_occurrences(name: str, limit: int = 300):
    _require_supported(name)
    members = merge.members(name)
    per_member = max(1, limit // len(members))
    points = []
    for member in members:
        for p in occurrences.get_occurrences(member, per_member):
            points.append({**p, "species": member})
    return {"species": name, "members": members, "source": "GBIF", "points": points}


# ----------------------------------------------------------------- accuracy
@app.get("/api/accuracy")
def accuracy():
    return db.accuracy_report()
'@

Write-File "app\db.py" @'
"""SQLite storage: observations, detections, and a small HTTP cache."""
import json
import sqlite3
import time
from collections import Counter, defaultdict
from contextlib import contextmanager
from typing import Optional

from . import merge
from .config import settings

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


def accuracy_report() -> dict:
    with connect() as conn:
        total = conn.execute("SELECT COUNT(*) FROM detections").fetchone()[0]
        rows = conn.execute(
            "SELECT status, top1_label, candidates, verified_label FROM detections "
            "WHERE verified_label IS NOT NULL").fetchall()
    n = len(rows)
    if n == 0:
        return {"total_detections": total, "verified_detections": 0,
                "message": "No verified observations yet."}

    top1 = top3 = genus_ok = abstained = 0
    confident_n = confident_ok = 0
    per = defaultdict(lambda: {"support": 0, "correct": 0})
    confusions: Counter = Counter()

    for r in rows:
        truth, pred = merge.canonical(r["verified_label"]), merge.canonical(r["top1_label"])
        cands: list[str] = []
        for c in json.loads(r["candidates"]):
            name = merge.canonical(c["species"])
            if name not in cands:
                cands.append(name)
        per[truth]["support"] += 1
        if r["status"] in ("other_marine_organism", "low_confidence"):
            abstained += 1
        if pred == truth:
            top1 += 1
            per[truth]["correct"] += 1
        else:
            confusions[(pred, truth)] += 1
        if truth in cands[:3]:
            top3 += 1
        if pred and truth and pred.split()[0] == truth.split()[0]:
            genus_ok += 1
        if r["status"] == "species":
            confident_n += 1
            confident_ok += int(pred == truth)

    return {
        "total_detections": total,
        "verified_detections": n,
        "top1_accuracy": round(top1 / n, 3),
        "top3_accuracy": round(top3 / n, 3),
        "genus_accuracy": round(genus_ok / n, 3),
        "accuracy_when_confident": round(confident_ok / confident_n, 3) if confident_n else None,
        "abstained": abstained,
        "per_species": {k: {**v, "recall": round(v["correct"] / v["support"], 3)} for k, v in per.items()},
        "top_confusions": [
            {"predicted": p, "actually": t, "count": c} for (p, t), c in confusions.most_common(10)
        ],
    }
'@

Write-File "app\services\classifier.py" @'
"""Species classifier (ONNX). Outputs calibrated top-k probabilities for one crop.

IMPORTANT: preprocessing here (square resize + ImageNet mean/std) must match how you trained.
Change SIZE_DEFAULT / MEAN / STD / the resize if your training pipeline differs.
The model is assumed to output raw logits.

Species listed together in models/merge_groups.json are reported as one class (probabilities summed).
"""
import json

import cv2
import numpy as np
import onnxruntime as ort

from .. import merge
from ..config import OTHER_LABEL, settings

MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)
SIZE_DEFAULT = 224


class Classifier:
    def __init__(self) -> None:
        self.session = None
        self.labels: list[str] = []
        self.supported: list[str] = []   # labels the app can name (merged, without "other")
        self.size = SIZE_DEFAULT
        if settings.classifier_path.exists() and settings.labels_path.exists():
            self.labels = json.loads(settings.labels_path.read_text(encoding="utf-8-sig"))
            self.session = ort.InferenceSession(
                str(settings.classifier_path), providers=["CPUExecutionProvider"])
            inp = self.session.get_inputs()[0]
            self.input_name = inp.name
            if isinstance(inp.shape[2], int):
                self.size = inp.shape[2]
            n_out = self.session.get_outputs()[0].shape[-1]
            if isinstance(n_out, int) and n_out != len(self.labels):
                raise RuntimeError(
                    f"labels.json has {len(self.labels)} entries but the model outputs {n_out} classes.")
            self.supported = self._supported_labels()

    def _supported_labels(self) -> list[str]:
        out: list[str] = []
        for label in self.labels:
            name = merge.canonical(label)
            if name != OTHER_LABEL and name not in out:
                out.append(name)
        return out

    @property
    def loaded(self) -> bool:
        return self.session is not None

    def predict(self, rgb_crop: np.ndarray, top_k: int) -> list[tuple[str, float]]:
        x = cv2.resize(rgb_crop, (self.size, self.size), interpolation=cv2.INTER_AREA)
        x = (x.astype(np.float32) / 255.0 - MEAN) / STD
        x = np.transpose(x, (2, 0, 1))[None].astype(np.float32)

        logits = self.session.run(None, {self.input_name: x})[0][0].astype(np.float64)
        logits = logits / settings.temperature
        logits -= logits.max()
        probs = np.exp(logits)
        probs /= probs.sum()

        # Add up the probabilities of merged species (e.g. both lionfish -> one class)
        merged: dict[str, float] = {}
        for i, p in enumerate(probs):
            name = merge.canonical(self.labels[i])
            merged[name] = merged.get(name, 0.0) + float(p)
        return sorted(merged.items(), key=lambda kv: -kv[1])[:top_k]
'@

Write-File "app\services\pipeline.py" @'
"""Orchestrates: quality gate -> detect -> classify each crop -> geo prior -> decision logic."""
from functools import lru_cache
from typing import Optional

import numpy as np

from .. import merge
from ..config import OTHER_LABEL, settings
from ..schemas import Candidate, DetectionOut, QualityReport
from . import knowledge, occurrences
from .classifier import Classifier
from .detector import Detector
from .quality import assess_quality


def genus_of(label: str) -> str:
    return label.split()[0]


def _crop(rgb: np.ndarray, box: list[float], pad: float) -> np.ndarray:
    h, w = rgb.shape[:2]
    x1, y1, x2, y2 = box
    bw, bh = x2 - x1, y2 - y1
    x1, y1 = max(0, int(x1 - bw * pad)), max(0, int(y1 - bh * pad))
    x2, y2 = min(w, int(x2 + bw * pad)), min(h, int(y2 + bh * pad))
    if x2 - x1 < 2 or y2 - y1 < 2:
        return rgb
    return rgb[y1:y2, x1:x2]


def _geo_prior(cands: list[tuple[str, float]], lat: Optional[float], lon: Optional[float]):
    """Down-weight candidate species that GBIF has never recorded near the photo's location.

    Only the top 3 candidates (with p >= 0.05) are checked, to keep latency low.
    The probability mass outside the top-k is kept, so confidence is not inflated.
    """
    if lat is None or lon is None or not settings.use_geo_prior:
        return cands, False

    rest = max(0.0, 1.0 - sum(p for _, p in cands))
    adjusted, penalised = [], False
    for i, (label, p) in enumerate(cands):
        weight = 1.0
        if i < 3 and p >= 0.05 and label != OTHER_LABEL:
            if occurrences.has_nearby_any(merge.members(label), lat, lon) is False:
                weight, penalised = settings.geo_penalty, True
        adjusted.append((label, p * weight))

    if not penalised:
        return cands, False
    total = sum(p for _, p in adjusted) + rest
    out = sorted(((label, p / total) for label, p in adjusted), key=lambda x: -x[1])
    return out, True


def _decide(box, det_conf, cands, geo_applied) -> DetectionOut:
    (l1, p1) = cands[0]
    (l2, p2) = cands[1] if len(cands) > 1 else (None, 0.0)
    candidates = [Candidate(species=l, probability=round(p, 4)) for l, p in cands]
    base = dict(box=box, detector_confidence=round(det_conf, 3), candidates=candidates,
                geo_prior_applied=geo_applied)

    # 1. Model says "other", or nothing is convincing -> generic organism
    if l1 == OTHER_LABEL or p1 < settings.low_conf:
        return DetectionOut(
            status="other_marine_organism", label="Other marine organism",
            confidence=round(p1, 3),
            note="Not confidently matched to a supported species.", **base)

    # 2. Look-alikes: top two are in the same genus and close together -> report genus only
    same_genus = (l2 is not None and l2 != OTHER_LABEL and genus_of(l1) == genus_of(l2))
    if same_genus and (p1 - p2) < settings.genus_margin and (p1 + p2) >= settings.genus_min_mass:
        g = genus_of(l1)
        return DetectionOut(
            status="genus_level", label=f"{g} sp.", genus=g,
            confidence=round(p1 + p2, 3),
            note=f"Visually similar species ({l1} / {l2}); cannot be separated reliably from this photo.",
            **base)

    # 3. Confident species call
    if p1 >= settings.high_conf and (p1 - p2) >= settings.species_margin:
        return DetectionOut(
            status="species", label=l1, species=l1, genus=genus_of(l1),
            common_name=knowledge.common_name(l1), confidence=round(p1, 3), **base)

    # 4. Plausible but uncertain
    return DetectionOut(
        status="low_confidence", label=f"Possibly {l1}", genus=genus_of(l1),
        common_name=knowledge.common_name(l1), confidence=round(p1, 3),
        note="Low confidence: check the alternative candidates.", **base)


class Pipeline:
    def __init__(self) -> None:
        self.detector = Detector()
        self.classifier = Classifier()

    def run(self, rgb: np.ndarray, lat: Optional[float], lon: Optional[float]
            ) -> tuple[QualityReport, list[DetectionOut]]:
        quality = assess_quality(rgb)
        if not quality.usable:
            return quality, []

        detections: list[DetectionOut] = []
        for box, det_conf in self.detector.detect(rgb):
            crop = _crop(rgb, box, settings.crop_padding)
            cands = self.classifier.predict(crop, settings.top_k)
            cands, geo_applied = _geo_prior(cands, lat, lon)
            detections.append(_decide(box, det_conf, cands, geo_applied))
        return quality, detections


@lru_cache(maxsize=1)
def get_pipeline() -> Pipeline:
    return Pipeline()
'@

Write-File "app\services\occurrences.py" @'
"""Where has a species been recorded? Uses the free GBIF API, cached in SQLite."""
from typing import Optional

import httpx

from .. import db
from ..config import settings
from .http import client

GBIF = "https://api.gbif.org/v1"
DAY = 86400


def taxon_key(name: str) -> Optional[int]:
    key = f"gbif-key:{name}"
    cached = db.cache_get(key, 90 * DAY)
    if cached is not db.MISS:
        return cached
    try:
        r = client.get(f"{GBIF}/species/match", params={"name": name})
        r.raise_for_status()
        data = r.json()
    except (httpx.HTTPError, ValueError):
        return None  # network problem: don't cache the failure
    value = data.get("usageKey") if data.get("matchType") != "NONE" else None
    db.cache_set(key, value)
    return value


def has_nearby(name: str, lat: float, lon: float) -> Optional[bool]:
    """True/False if GBIF has/hasn't got records within the radius; None if unknown (lookup failed)."""
    rad = settings.geo_radius_deg
    tk = taxon_key(name)
    if tk is None:
        return None

    # Snap to a grid cell so nearby uploads share cache entries.
    clat, clon = round(lat / rad) * rad, round(lon / rad) * rad
    ck = f"gbif-near:{tk}:{clat}:{clon}:{rad}"
    cached = db.cache_get(ck, 30 * DAY)
    if cached is not db.MISS:
        return cached

    params = {
        "taxonKey": tk, "hasCoordinate": "true", "limit": 0,
        "decimalLatitude": f"{max(-90, clat - rad)},{min(90, clat + rad)}",
        "decimalLongitude": f"{max(-180, clon - rad)},{min(180, clon + rad)}",
    }
    try:
        r = client.get(f"{GBIF}/occurrence/search", params=params)
        r.raise_for_status()
        found = r.json().get("count", 0) > 0
    except (httpx.HTTPError, ValueError):
        return None
    db.cache_set(ck, found)
    return found


def get_occurrences(name: str, limit: int = 300) -> list[dict]:
    """Up to 300 georeferenced GBIF records for the species (for the 'previously recorded' map layer)."""
    tk = taxon_key(name)
    if tk is None:
        return []
    ck = f"gbif-occ:{tk}:{limit}"
    cached = db.cache_get(ck, 7 * DAY)
    if cached is not db.MISS:
        return cached

    params = {"taxonKey": tk, "hasCoordinate": "true", "hasGeospatialIssue": "false",
              "limit": min(limit, 300)}
    try:
        r = client.get(f"{GBIF}/occurrence/search", params=params)
        r.raise_for_status()
        results = r.json().get("results", [])
    except (httpx.HTTPError, ValueError):
        return []

    points = [{
        "gbif_key": x.get("key"),
        "latitude": x.get("decimalLatitude"),
        "longitude": x.get("decimalLongitude"),
        "event_date": x.get("eventDate"),
        "country": x.get("country"),
        "dataset": x.get("datasetName"),
        "basis_of_record": x.get("basisOfRecord"),
    } for x in results if x.get("decimalLatitude") is not None and x.get("decimalLongitude") is not None]
    db.cache_set(ck, points)
    return points


def has_nearby_any(names: list[str], lat: float, lon: float) -> Optional[bool]:
    """For merged classes: True if ANY member was recorded nearby, False only if NONE was, else None."""
    results = [has_nearby(n, lat, lon) for n in names]
    if any(r is True for r in results):
        return True
    if all(r is False for r in results):
        return False
    return None
'@

Write-File "app\services\knowledge.py" @'
"""Species information.

Biology / habitat / ecological importance come from YOUR curated data/species_info.json, so only
vetted text is shown. Taxonomy (WoRMS) and a short summary (Wikipedia) are fetched live and cached.
Any field with no reliable data is returned as null, so the UI can hide it.
"""
import json
from typing import Optional
from urllib.parse import quote

import httpx

from .. import db, merge
from ..config import settings
from .http import client

DAY = 86400
_curated: dict = {}


def load_curated() -> None:
    global _curated
    _curated = {}
    if settings.species_info_path.exists():
        _curated = json.loads(settings.species_info_path.read_text(encoding="utf-8-sig"))
    groups_file = settings.species_info_path.with_name("species_info_groups.json")   # entries for merged classes
    if groups_file.exists():
        _curated.update(json.loads(groups_file.read_text(encoding="utf-8-sig")))


load_curated()


def curated(label: str) -> dict:
    return _curated.get(label, {})


def common_name(label: str) -> Optional[str]:
    return curated(label).get("common_name")


def _worms(name: str) -> Optional[dict]:
    key = f"worms:{name}"
    cached = db.cache_get(key, 30 * DAY)
    if cached is not db.MISS:
        return cached
    try:
        r = client.get(
            f"https://www.marinespecies.org/rest/AphiaRecordsByName/{quote(name)}",
            params={"like": "false", "marine_only": "true"})
        if r.status_code == 204:          # no match
            data = None
        else:
            r.raise_for_status()
            recs = r.json()
            rec = next((x for x in recs if x.get("status") == "accepted"), recs[0])
            data = {
                "aphia_id": rec.get("AphiaID"), "valid_name": rec.get("valid_name"),
                "authority": rec.get("authority"), "status": rec.get("status"),
                "kingdom": rec.get("kingdom"), "phylum": rec.get("phylum"),
                "class": rec.get("class"), "order": rec.get("order"),
                "family": rec.get("family"), "genus": rec.get("genus"), "url": rec.get("url"),
            }
    except (httpx.HTTPError, ValueError, IndexError):
        return None
    db.cache_set(key, data)
    return data


def _wikipedia(name: str) -> Optional[dict]:
    key = f"wiki:{name}"
    cached = db.cache_get(key, 30 * DAY)
    if cached is not db.MISS:
        return cached
    try:
        r = client.get(
            f"https://en.wikipedia.org/api/rest_v1/page/summary/{quote(name.replace(' ', '_'))}")
        if r.status_code == 404:
            data = None
        else:
            r.raise_for_status()
            j = r.json()
            data = {"summary": j.get("extract"),
                    "url": j.get("content_urls", {}).get("desktop", {}).get("page")}
    except (httpx.HTTPError, ValueError):
        return None
    db.cache_set(key, data)
    return data


def get_species_info(label: str) -> dict:
    cur = curated(label)
    mem = merge.members(label)
    lookup = label if len(mem) == 1 else label.split()[0]   # merged class -> look up the genus
    worms = _worms(lookup)
    wiki = _wikipedia(lookup)
    return {
        "scientific_name": label,
        "members": mem if len(mem) > 1 else None,
        "common_name": cur.get("common_name"),
        "biology": cur.get("biology"),
        "habitat": cur.get("habitat"),
        "ecological_importance": cur.get("ecological_importance"),
        "conservation_status": cur.get("conservation_status"),
        "taxonomy": worms,
        "summary": wiki.get("summary") if wiki else None,
        "sources": {
            "curated": cur.get("sources", []),
            "worms": worms.get("url") if worms else None,
            "wikipedia": wiki.get("url") if wiki else None,
        },
    }
'@

Write-File "models\merge_groups.json" @'
{
  "Pterois volitans-miles complex": ["Pterois volitans", "Pterois miles"]
}
'@

Write-File "data\species_info_groups.json" @'
{
  "Pterois volitans-miles complex": {
    "common_name": "Lionfish (red lionfish / devil firefish)",
    "biology": "STARTER TEXT - verify against FishBase/primary literature before relying on it. Pterois volitans and Pterois miles look so alike that they cannot be told apart reliably from photographs, so they are reported together as the P. volitans/miles complex. Venomous, slow-moving ambush predators of small fishes and crustaceans.",
    "habitat": "STARTER TEXT - verify. Coral and rocky reefs, lagoons, mangroves and artificial structures in warm, shallow to mid-depth waters.",
    "ecological_importance": "STARTER TEXT - verify. Native to the Indo-Pacific and the Indian Ocean/Red Sea; established invasive predators in the western Atlantic, Caribbean and Mediterranean, where they can reduce numbers of native reef fish.",
    "conservation_status": null,
    "sources": []
  }
}
'@

Write-Host ""
Write-Host "Done. Restart the server (Ctrl+C, then):"
Write-Host "  uvicorn app.main:app --reload --port 8000"
Write-Host "Then check:  curl.exe http://127.0.0.1:8000/health   (merged_groups should list the lionfish class)"
