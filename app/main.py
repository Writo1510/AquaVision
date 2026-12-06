"""Marine Species Detector & Classifier - FastAPI backend."""
import hmac
import io
import os
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime
from pathlib import Path
from typing import Optional

import numpy as np
from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile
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

# ------------------------------------------------------------ public-deployment protection
ADMIN_KEY = os.getenv("ADMIN_KEY", "")
PUBLIC = os.getenv("PUBLIC_MODE", "") == "1" or bool(ADMIN_KEY)
RATE_PER_MIN = int(os.getenv("RATE_PER_MIN", "15"))
_hits: dict[str, list[float]] = {}


def is_admin(request: Request) -> bool:
    if not PUBLIC:
        return True                                   # local use: everything open
    key = request.headers.get("x-admin-key", "")
    return bool(ADMIN_KEY) and hmac.compare_digest(key.encode(), ADMIN_KEY.encode())


def require_admin(request: Request) -> None:
    if not is_admin(request):
        raise HTTPException(401, "Admin key required.")


def rate_limit(request: Request) -> None:
    ip = (request.headers.get("x-forwarded-for") or (request.client.host if request.client else "?")).split(",")[0].strip()
    now = time.time()
    recent = [t for t in _hits.get(ip, []) if now - t < 60]
    if len(recent) >= RATE_PER_MIN:
        raise HTTPException(429, "Too many requests. Please wait a minute and try again.")
    recent.append(now)
    _hits[ip] = recent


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
def health(request: Request):
    p = get_pipeline()
    return {
        "status": "ok",
        "detector_loaded": p.detector.loaded,
        "classifier_loaded": p.classifier.loaded,
        "num_species": len(_supported_species()),
        "merged_groups": merge.GROUPS,
        "public_mode": PUBLIC,
        "admin": PUBLIC and is_admin(request),
    }


@app.post("/api/identify", response_model=IdentifyResponse)
def identify(
    request: Request,
    file: UploadFile = File(...),
    lat: Optional[float] = Form(None),
    lon: Optional[float] = Form(None),
    observed_at: Optional[str] = Form(None),
    notes: Optional[str] = Form(None),
    save: bool = Form(True),
):
    pipeline = get_pipeline()
    if PUBLIC and not is_admin(request):
        rate_limit(request)
        save = False                                  # visitors' photos are never stored on the server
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
@app.get("/api/observations", dependencies=[Depends(require_admin)])
def list_observations(limit: int = 50, offset: int = 0, species: Optional[str] = None):
    return db.list_observations(min(limit, 200), offset, species)


@app.get("/api/observations/geojson", dependencies=[Depends(require_admin)])   # must stay above /{obs_id}
def observations_geojson():
    return db.observations_geojson()


@app.get("/api/observations/{obs_id}", dependencies=[Depends(require_admin)])
def get_observation(obs_id: int):
    obs = db.get_observation(obs_id)
    if not obs:
        raise HTTPException(404, "Observation not found.")
    return obs


@app.delete("/api/observations/{obs_id}", status_code=204, dependencies=[Depends(require_admin)])
def delete_observation(obs_id: int):
    filename = db.delete_observation(obs_id)
    if filename is None:
        raise HTTPException(404, "Observation not found.")
    (settings.upload_dir / filename).unlink(missing_ok=True)


@app.patch("/api/detections/{det_id}/verify", dependencies=[Depends(require_admin)])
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
@app.get("/api/accuracy", dependencies=[Depends(require_admin)])
def accuracy():
    return db.accuracy_report()


# the backend also serves the frontend, so one address hosts the whole app (keep this LAST)
_frontend = Path(__file__).resolve().parent.parent / "frontend"
if _frontend.exists():
    app.mount("/", StaticFiles(directory=_frontend, html=True), name="frontend")
