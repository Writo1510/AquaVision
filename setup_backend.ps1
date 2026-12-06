# setup_backend.ps1
# Run this inside an EMPTY project folder (e.g. $HOME\marine-id). It creates the whole FastAPI backend.
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\setup_backend.ps1
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-File([string]$RelPath, [string]$Content) {
    $full = Join-Path (Get-Location).Path $RelPath
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($full, $Content, $utf8NoBom)
    Write-Host "  created $RelPath"
}

Write-Host "Creating Marine ID backend in $((Get-Location).Path) ..."
New-Item -ItemType Directory -Force -Path "data\uploads", "models", "test_images" | Out-Null

Write-File "README.md" @'
# Marine ID backend (FastAPI) - Windows PowerShell guide

Requires Python 3.10 - 3.12 (check with `python --version`).

## 1. Create the project folder and generate the files
```powershell
mkdir $HOME\marine-id
cd $HOME\marine-id
# save setup_backend.ps1 into this folder, then:
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
Unblock-File .\setup_backend.ps1
.\setup_backend.ps1
```

## 2. Virtual environment + dependencies
```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
pip install -r requirements.txt
pip install -r requirements-dev.txt     # only for the dummy-model test script
```

## 3. Dummy model + test image (to test the plumbing before real training)
```powershell
python scripts\make_dummy_models.py
python scripts\make_test_image.py
```

## 4. Run the server
```powershell
uvicorn app.main:app --reload --port 8000
```
Open http://127.0.0.1:8000/docs for interactive docs.

## 5. Test (second PowerShell window; activate the venv again only if you run Python)
```powershell
cd $HOME\marine-id
curl.exe http://127.0.0.1:8000/health
curl.exe -F "file=@test_images\test.jpg" -F "lat=-8.4" -F "lon=115.2" -F "observed_at=2026-11-20" http://127.0.0.1:8000/api/identify
curl.exe http://127.0.0.1:8000/api/observations
curl.exe http://127.0.0.1:8000/api/observations/geojson
curl.exe "http://127.0.0.1:8000/api/species/Pterois%20volitans/occurrences"
Invoke-RestMethod -Method Patch -Uri http://127.0.0.1:8000/api/detections/1/verify -ContentType "application/json" -Body '{"verified_label":"Pterois miles"}'
curl.exe http://127.0.0.1:8000/api/accuracy
```

## 6. Swap in real models later
Delete the dummy `models\classifier.onnx` and `models\labels.json`, then put your real
`classifier.onnx`, `labels.json` and (optionally) `detector.onnx` in `models\`.
See scripts\export_models.md. Restart uvicorn.

## Endpoints
| Method | Path | Purpose |
|---|---|---|
| GET | /health | model status |
| POST | /api/identify | upload photo -> detections (+ saves observation) |
| GET | /api/observations | list saved observations |
| GET | /api/observations/geojson | map layer of saved observations |
| GET/DELETE | /api/observations/{id} | one observation |
| PATCH | /api/detections/{id}/verify | record the verified species |
| GET | /api/species | supported species |
| GET | /api/species/{name} | biology, habitat, ecology, taxonomy |
| GET | /api/species/{name}/occurrences | GBIF records for the map |
| GET | /api/accuracy | predictions vs verified observations |

## Tuning
Thresholds are environment variables (see app\config.py). In PowerShell, set one before starting the server:
```powershell
$env:HIGH_CONF = "0.8"; $env:USE_GEO_PRIOR = "0"
uvicorn app.main:app --reload --port 8000
```

## Troubleshooting
- "running scripts is disabled": run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` in that window.
- `python` not found: install Python from python.org (tick "Add to PATH"), or use `py -3.12` instead of `python`.
- 503 "Classifier model not found": run step 3, or add your real model files to `models\`.
- Port 8000 busy: use `--port 8001`.
- `ModuleNotFoundError`: the venv is not active (`.\.venv\Scripts\Activate.ps1`) or step 2 did not finish.
'@

Write-File "requirements-dev.txt" @'
# Only needed for scripts/make_dummy_models.py (a plumbing test), not for running the API.
onnx>=1.15
'@

Write-File "requirements.txt" @'
fastapi>=0.110
uvicorn[standard]>=0.29
python-multipart>=0.0.9
onnxruntime>=1.17
opencv-python-headless>=4.9
numpy
pillow>=10.2
httpx>=0.27
pydantic>=2.6
'@

Write-File "app\__init__.py" @'

'@

Write-File "app\config.py" @'
"""Central configuration. Every value can be overridden with an environment variable."""
import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
OTHER_LABEL = "other_marine_organism"


def _env(name: str, default: str) -> str:
    return os.getenv(name, default)


class Settings:
    # ---- paths ----
    detector_path = Path(_env("DETECTOR_PATH", str(BASE_DIR / "models" / "detector.onnx")))
    classifier_path = Path(_env("CLASSIFIER_PATH", str(BASE_DIR / "models" / "classifier.onnx")))
    labels_path = Path(_env("LABELS_PATH", str(BASE_DIR / "models" / "labels.json")))
    species_info_path = Path(_env("SPECIES_INFO_PATH", str(BASE_DIR / "data" / "species_info.json")))
    db_path = Path(_env("DB_PATH", str(BASE_DIR / "data" / "marine_id.db")))
    upload_dir = Path(_env("UPLOAD_DIR", str(BASE_DIR / "data" / "uploads")))

    # ---- uploads ----
    max_upload_mb = int(_env("MAX_UPLOAD_MB", "15"))
    allowed_types = {"image/jpeg", "image/png", "image/webp"}

    # ---- detector ----
    detector_conf = float(_env("DETECTOR_CONF", "0.25"))
    detector_iou = float(_env("DETECTOR_IOU", "0.50"))
    max_detections = int(_env("MAX_DETECTIONS", "20"))
    crop_padding = float(_env("CROP_PADDING", "0.10"))  # extra context around each box

    # ---- classifier + decision thresholds ----
    temperature = float(_env("TEMPERATURE", "1.0"))      # fit on a validation set to calibrate
    top_k = int(_env("TOP_K", "5"))
    high_conf = float(_env("HIGH_CONF", "0.70"))         # confident species call
    low_conf = float(_env("LOW_CONF", "0.35"))           # below this -> "other marine organism"
    species_margin = float(_env("SPECIES_MARGIN", "0.25"))  # top1 - top2 needed for a species call
    genus_margin = float(_env("GENUS_MARGIN", "0.25"))      # same-genus top1/top2 closer than this -> genus level
    genus_min_mass = float(_env("GENUS_MIN_MASS", "0.50"))  # top1+top2 mass needed for a genus call

    # ---- geographic prior (GBIF) ----
    use_geo_prior = _env("USE_GEO_PRIOR", "1") == "1"
    geo_radius_deg = float(_env("GEO_RADIUS_DEG", "3.0"))
    geo_penalty = float(_env("GEO_PENALTY", "0.35"))     # weight for species never recorded nearby

    # ---- external HTTP ----
    http_timeout = float(_env("HTTP_TIMEOUT", "8"))
    user_agent = _env("USER_AGENT", "marine-id/0.1 (contact: your-email@example.com)")

    cors_origins = _env("CORS_ORIGINS", "http://localhost:5173,http://localhost:3000,http://127.0.0.1:5173").split(",")


settings = Settings()
'@

Write-File "app\db.py" @'
"""SQLite storage: observations, detections, and a small HTTP cache."""
import json
import sqlite3
import time
from collections import Counter, defaultdict
from contextlib import contextmanager
from typing import Optional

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
        where = ("WHERE EXISTS (SELECT 1 FROM detections d WHERE d.observation_id = o.id "
                 "AND (d.top1_label = ? OR d.verified_label = ?))")
        params += [species, species]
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
        truth, pred = r["verified_label"], r["top1_label"]
        cands = [c["species"] for c in json.loads(r["candidates"])]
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

Write-File "app\exif.py" @'
"""Read GPS position and capture date from a photo's EXIF block, when present."""
from datetime import datetime
from typing import Optional

from PIL import Image

GPS_IFD = 0x8825
EXIF_IFD = 0x8769


def _to_decimal(dms, ref) -> Optional[float]:
    try:
        d, m, s = (float(x) for x in dms)
    except Exception:
        return None
    value = d + m / 60 + s / 3600
    return -value if str(ref) in ("S", "W") else value


def extract_exif(img: Image.Image) -> tuple[Optional[float], Optional[float], Optional[str]]:
    """Return (latitude, longitude, ISO datetime) - each None if unavailable."""
    lat = lon = taken = None
    try:
        exif = img.getexif()
        gps = exif.get_ifd(GPS_IFD)
        if gps and 2 in gps and 4 in gps:
            lat = _to_decimal(gps[2], gps.get(1))
            lon = _to_decimal(gps[4], gps.get(3))
        sub = exif.get_ifd(EXIF_IFD)
        raw = sub.get(36867) or sub.get(36868) or exif.get(306)  # DateTimeOriginal / Digitized / DateTime
        if raw:
            taken = datetime.strptime(str(raw).strip(), "%Y:%m:%d %H:%M:%S").isoformat()
    except Exception:
        pass
    if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180):
        lat = lon = None
    return lat, lon, taken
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

from . import db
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
    return [s for s in get_pipeline().classifier.labels if s != OTHER_LABEL]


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
    return {"species": name, "source": "GBIF", "points": occurrences.get_occurrences(name, limit)}


# ----------------------------------------------------------------- accuracy
@app.get("/api/accuracy")
def accuracy():
    return db.accuracy_report()
'@

Write-File "app\schemas.py" @'
from typing import Literal, Optional

from pydantic import BaseModel

Status = Literal["species", "genus_level", "low_confidence", "other_marine_organism"]


class Candidate(BaseModel):
    species: str
    probability: float


class QualityReport(BaseModel):
    usable: bool
    width: int
    height: int
    blur_score: float
    brightness: float
    contrast: float
    issues: list[str] = []    # severe problems: image is rejected
    warnings: list[str] = []  # soft problems: image is processed, user is warned


class DetectionOut(BaseModel):
    id: Optional[int] = None
    box: list[float]                 # x1, y1, x2, y2 in original-image pixels
    detector_confidence: float
    status: Status
    label: str                       # text to display
    species: Optional[str] = None    # set only for status == "species"
    genus: Optional[str] = None
    common_name: Optional[str] = None
    confidence: float
    candidates: list[Candidate]
    geo_prior_applied: bool = False
    note: Optional[str] = None


class IdentifyResponse(BaseModel):
    image_status: Literal["ok", "unclear_image", "no_organism_found"]
    message: Optional[str] = None
    observation_id: Optional[int] = None
    image_url: Optional[str] = None
    width: int
    height: int
    quality: QualityReport
    detections: list[DetectionOut]
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    location_source: Optional[Literal["user", "exif"]] = None
    observed_at: Optional[str] = None


class VerifyRequest(BaseModel):
    verified_label: str
    verified_by: Optional[str] = None
'@

Write-File "data\species_info.json" @'
{
  "Pterois volitans": {
    "common_name": "Red lionfish",
    "biology": "STARTER TEXT - verify against FishBase/primary literature before relying on it. Venomous, slow-moving reef fish with elongated fin spines; ambush predator of small fishes and crustaceans.",
    "habitat": "STARTER TEXT - verify. Coral reefs, rocky reefs, lagoons and artificial structures in warm shallow to mid-depth waters.",
    "ecological_importance": "STARTER TEXT - verify. Native to the Indo-Pacific; an established invasive predator in the western Atlantic and Caribbean where it can reduce numbers of native reef fish.",
    "conservation_status": null,
    "sources": []
  },
  "Pterois miles": {
    "common_name": "Devil firefish (common lionfish)",
    "biology": "STARTER TEXT - verify against FishBase/primary literature before relying on it. Venomous ambush predator very similar in appearance to Pterois volitans.",
    "habitat": "STARTER TEXT - verify. Reefs, rocky areas and harbours in warm waters.",
    "ecological_importance": "STARTER TEXT - verify. Native to the Indian Ocean and Red Sea; established as an invasive species in the Mediterranean.",
    "conservation_status": null,
    "sources": []
  }
}
'@

Write-File "models\labels.example.json" @'
["Pterois volitans", "Pterois miles", "other_marine_organism"]
'@

Write-File "scripts\export_models.md" @'
# Exporting your models to ONNX

## Detector (Ultralytics YOLOv8 / YOLO11, trained in Colab)
```bash
yolo export model=best.pt format=onnx imgsz=640 opset=12 simplify=True
# rename best.onnx -> models/detector.onnx
```

## Classifier (PyTorch) - adapt to your own model class
```python
import torch, json
model = ...            # your trained classifier, loaded with weights
model.eval()
size = 224             # use the size you trained at
dummy = torch.randn(1, 3, size, size)
torch.onnx.export(model, dummy, "classifier.onnx", opset_version=17,
                  input_names=["input"], output_names=["logits"],
                  dynamic_axes={"input": {0: "batch"}, "logits": {0: "batch"}})

# class names IN THE SAME ORDER as the model's output indices
json.dump(class_names, open("labels.json", "w"), indent=2)
```
Put `classifier.onnx` and `labels.json` in `models/`. Add an `other_marine_organism` class to
`class_names` only if you trained one; otherwise the backend falls back to it via the confidence threshold.
'@

Write-File "scripts\make_dummy_models.py" @'
"""Create a DUMMY classifier so you can test the whole API before you have a real model.

The dummy ignores what is in the photo and returns arbitrary (but valid) probabilities.
It exists only to prove that upload -> quality check -> classify -> decision logic -> database
-> map all work. Delete models/classifier.onnx and models/labels.json when your real model is ready.

Run from the project folder:   python scripts/make_dummy_models.py
"""
import json
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

MODELS = Path(__file__).resolve().parent.parent / "models"
MODELS.mkdir(exist_ok=True)

LABELS = ["Pterois volitans", "Pterois miles", "Amphiprion ocellaris", "Chelonia mydas", "other_marine_organism"]
SIZE = 224
n = len(LABELS)

rng = np.random.default_rng(7)
W = (rng.normal(size=(3, n)) * 4).astype(np.float32)   # maps mean R,G,B -> class scores
B = np.zeros(n, dtype=np.float32)

nodes = [
    helper.make_node("GlobalAveragePool", ["input"], ["gap"]),
    helper.make_node("Flatten", ["gap"], ["flat"], axis=1),
    helper.make_node("Gemm", ["flat", "W", "B"], ["logits"]),
]
graph = helper.make_graph(
    nodes, "dummy_classifier",
    [helper.make_tensor_value_info("input", TensorProto.FLOAT, ["batch", 3, SIZE, SIZE])],
    [helper.make_tensor_value_info("logits", TensorProto.FLOAT, ["batch", n])],
    [numpy_helper.from_array(W, "W"), numpy_helper.from_array(B, "B")],
)
model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)])
model.ir_version = 8  # keeps it loadable by older onnxruntime versions
onnx.checker.check_model(model)

onnx.save(model, str(MODELS / "classifier.onnx"))
(MODELS / "labels.json").write_text(json.dumps(LABELS, indent=2), encoding="utf-8")
print("Wrote models/classifier.onnx and models/labels.json (DUMMY - random-ish predictions).")
'@

Write-File "scripts\make_test_image.py" @'
"""Create a synthetic 'underwater-looking' test photo (no real animal in it) at test_images/test.jpg.
It is only for checking that the API accepts an upload and passes the image-quality gate.
Run from the project folder:   python scripts/make_test_image.py
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

out = Path(__file__).resolve().parent.parent / "test_images"
out.mkdir(exist_ok=True)

rng = np.random.default_rng(1)
h, w = 600, 800
y = np.linspace(0, 1, h)[:, None]
img = np.zeros((h, w, 3), dtype=np.float32)
img[..., 0] = 20 + 40 * y            # red falls off with depth
img[..., 1] = 90 + 60 * (1 - y)
img[..., 2] = 150 + 50 * (1 - y)
for _ in range(25):                  # soft blobs for texture
    cx, cy, r = rng.integers(0, w), rng.integers(0, h), rng.integers(20, 90)
    yy, xx = np.ogrid[:h, :w]
    mask = (xx - cx) ** 2 + (yy - cy) ** 2 < r ** 2
    img[mask] += rng.normal(0, 30, 3)
img += rng.normal(0, 12, img.shape)  # sensor-like noise so the image is not 'too smooth'
img = np.clip(img, 0, 255).astype(np.uint8)
Image.fromarray(img).filter(ImageFilter.GaussianBlur(0.6)).save(out / "test.jpg", quality=92)
print("Wrote test_images/test.jpg")
'@

Write-File "app\services\__init__.py" @'

'@

Write-File "app\services\classifier.py" @'
"""Species classifier (ONNX). Outputs calibrated top-k probabilities for one crop.

IMPORTANT: preprocessing here (square resize + ImageNet mean/std) must match how you trained.
Change SIZE_DEFAULT / MEAN / STD / the resize if your training pipeline differs.
The model is assumed to output raw logits.
"""
import json

import cv2
import numpy as np
import onnxruntime as ort

from ..config import settings

MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)
SIZE_DEFAULT = 224


class Classifier:
    def __init__(self) -> None:
        self.session = None
        self.labels: list[str] = []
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

        order = np.argsort(-probs)[:top_k]
        return [(self.labels[i], float(probs[i])) for i in order]
'@

Write-File "app\services\detector.py" @'
"""One-class 'organism' detector (YOLOv8 / YOLO11 exported to ONNX), run on CPU.

Expected ONNX output shape: (1, 4 + num_classes, N) with boxes as (cx, cy, w, h) in input pixels.
That is what `yolo export format=onnx` produces for YOLOv8 / YOLO11 detection models.
"""
import cv2
import numpy as np
import onnxruntime as ort

from ..config import settings


class Detector:
    def __init__(self) -> None:
        self.session = None
        self.imgsz = 640
        if settings.detector_path.exists():
            self.session = ort.InferenceSession(
                str(settings.detector_path), providers=["CPUExecutionProvider"])
            inp = self.session.get_inputs()[0]
            self.input_name = inp.name
            if isinstance(inp.shape[2], int):
                self.imgsz = inp.shape[2]

    @property
    def loaded(self) -> bool:
        return self.session is not None

    def _letterbox(self, rgb: np.ndarray):
        h, w = rgb.shape[:2]
        r = min(self.imgsz / h, self.imgsz / w)
        nh, nw = int(round(h * r)), int(round(w * r))
        resized = cv2.resize(rgb, (nw, nh), interpolation=cv2.INTER_LINEAR)
        canvas = np.full((self.imgsz, self.imgsz, 3), 114, dtype=np.uint8)
        top, left = (self.imgsz - nh) // 2, (self.imgsz - nw) // 2
        canvas[top:top + nh, left:left + nw] = resized
        return canvas, r, left, top

    def detect(self, rgb: np.ndarray) -> list[tuple[list[float], float]]:
        """Return [(box_xyxy, confidence)] in original-image pixels."""
        h, w = rgb.shape[:2]
        if not self.loaded:
            # No detector yet: treat the whole image as one organism so the rest of the pipeline can be tested.
            return [([0.0, 0.0, float(w), float(h)], 1.0)]

        canvas, r, left, top = self._letterbox(rgb)
        blob = np.transpose(canvas.astype(np.float32) / 255.0, (2, 0, 1))[None]
        out = self.session.run(None, {self.input_name: blob})[0]   # (1, 4+nc, N)
        pred = out[0].T                                            # (N, 4+nc)

        scores = pred[:, 4:].max(axis=1)
        keep = scores >= settings.detector_conf
        pred, scores = pred[keep], scores[keep]
        if len(pred) == 0:
            return []

        cx, cy, bw, bh = pred[:, 0], pred[:, 1], pred[:, 2], pred[:, 3]
        x1 = np.clip((cx - bw / 2 - left) / r, 0, w)
        y1 = np.clip((cy - bh / 2 - top) / r, 0, h)
        x2 = np.clip((cx + bw / 2 - left) / r, 0, w)
        y2 = np.clip((cy + bh / 2 - top) / r, 0, h)

        xywh = [[float(a), float(b), float(c - a), float(d - b)] for a, b, c, d in zip(x1, y1, x2, y2)]
        idx = cv2.dnn.NMSBoxes(xywh, scores.astype(float).tolist(),
                               settings.detector_conf, settings.detector_iou)
        idx = np.array(idx).flatten()[: settings.max_detections]

        results = []
        for i in idx:
            if (x2[i] - x1[i]) < 8 or (y2[i] - y1[i]) < 8:
                continue
            results.append(([round(float(x1[i]), 1), round(float(y1[i]), 1),
                             round(float(x2[i]), 1), round(float(y2[i]), 1)], float(scores[i])))
        return results
'@

Write-File "app\services\http.py" @'
"""One shared HTTP client for GBIF / WoRMS / Wikipedia calls."""
import httpx

from ..config import settings

client = httpx.Client(
    timeout=settings.http_timeout,
    headers={"User-Agent": settings.user_agent},
    follow_redirects=True,
)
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

from .. import db
from ..config import settings
from .http import client

DAY = 86400
_curated: dict = {}


def load_curated() -> None:
    global _curated
    if settings.species_info_path.exists():
        _curated = json.loads(settings.species_info_path.read_text(encoding="utf-8-sig"))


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
    worms = _worms(label)
    wiki = _wikipedia(label)
    return {
        "scientific_name": label,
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
'@

Write-File "app\services\pipeline.py" @'
"""Orchestrates: quality gate -> detect -> classify each crop -> geo prior -> decision logic."""
from functools import lru_cache
from typing import Optional

import numpy as np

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
            if occurrences.has_nearby(label, lat, lon) is False:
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

Write-File "app\services\quality.py" @'
"""Image quality gate: flags photos that are too small, blurry, dark or blown out."""
import cv2
import numpy as np

from ..schemas import QualityReport


def assess_quality(rgb: np.ndarray) -> QualityReport:
    h, w = rgb.shape[:2]
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)

    # Measure on a normalised size so blur scores are comparable across resolutions.
    scale = 800 / max(h, w)
    if scale < 1:
        gray = cv2.resize(gray, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)

    blur = float(cv2.Laplacian(gray, cv2.CV_64F).var())
    brightness = float(gray.mean())
    contrast = float(gray.std())

    issues: list[str] = []    # severe -> image rejected
    warnings: list[str] = []  # soft -> processed, but user is warned

    if min(h, w) < 96:
        issues.append("image_too_small")
    elif min(h, w) < 224:
        warnings.append("low_resolution")

    if blur < 8:
        issues.append("too_blurry")
    elif blur < 30:
        warnings.append("soft_focus")

    if brightness < 20:
        issues.append("too_dark")
    elif brightness < 45:
        warnings.append("dark_image")
    if brightness > 245:
        issues.append("overexposed")

    if contrast < 20:
        warnings.append("low_contrast")  # typical of murky or very blue/green water

    return QualityReport(
        usable=not issues, width=w, height=h,
        blur_score=round(blur, 1), brightness=round(brightness, 1), contrast=round(contrast, 1),
        issues=issues, warnings=warnings,
    )
'@

Write-Host ""
Write-Host "Done. Next:"
Write-Host "  python -m venv .venv"
Write-Host "  .\.venv\Scripts\Activate.ps1"
Write-Host "  python -m pip install --upgrade pip"
Write-Host "  pip install -r requirements.txt"
Write-Host "  pip install -r requirements-dev.txt"
Write-Host "  python scripts\make_dummy_models.py"
Write-Host "  python scripts\make_test_image.py"
Write-Host "  uvicorn app.main:app --reload --port 8000"
