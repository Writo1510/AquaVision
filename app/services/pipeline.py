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