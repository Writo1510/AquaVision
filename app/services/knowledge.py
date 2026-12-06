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
        "distribution": cur.get("distribution"),
        "diet": cur.get("diet"),
        "behaviour": cur.get("behaviour"),
        "facts": cur.get("facts"),
        "taxonomy": worms,
        "summary": wiki.get("summary") if wiki else None,
        "sources": {
            "curated": cur.get("sources", []),
            "worms": worms.get("url") if worms else None,
            "wikipedia": wiki.get("url") if wiki else None,
        },
    }