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
    temperature = float(_env("TEMPERATURE", "0.902"))      # fit on a validation set to calibrate
    top_k = int(_env("TOP_K", "5"))
    high_conf = float(_env("HIGH_CONF", "0.90"))         # confident species call
    low_conf = float(_env("LOW_CONF", "0.60"))           # below this -> "other marine organism"
    species_margin = float(_env("SPECIES_MARGIN", "0.25"))  # top1 - top2 needed for a species call
    genus_margin = float(_env("GENUS_MARGIN", "0.25"))      # same-genus top1/top2 closer than this -> genus level
    genus_min_mass = float(_env("GENUS_MIN_MASS", "0.50"))  # top1+top2 mass needed for a genus call

    # ---- geographic prior (GBIF) ----
    use_geo_prior = _env("USE_GEO_PRIOR", "1") == "1"
    geo_radius_deg = float(_env("GEO_RADIUS_DEG", "3.0"))
    geo_penalty = float(_env("GEO_PENALTY", "0.35"))     # weight for species never recorded nearby

    # ---- external HTTP ----
    http_timeout = float(_env("HTTP_TIMEOUT", "8"))
    user_agent = _env("USER_AGENT", "marine-id/0.1 (contact: writoriddho@gmail.com)")

    cors_origins = _env("CORS_ORIGINS", "http://localhost:5173,http://localhost:3000,http://127.0.0.1:5173").split(",")


settings = Settings()
