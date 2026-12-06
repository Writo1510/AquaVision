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