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