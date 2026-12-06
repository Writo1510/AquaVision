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