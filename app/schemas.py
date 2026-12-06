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