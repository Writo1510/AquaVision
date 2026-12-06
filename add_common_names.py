"""Add common names for your species to data/species_info.json (keeps everything already in the file).

Run from your project folder:   python add_common_names.py
Then restart the backend (Ctrl+C, then uvicorn again) and refresh the app.
Existing common names are never overwritten. Species not in the file get an entry with only a common name;
all other fields stay empty (the app shows "Not available" for them until you add vetted text).
"""
import json
from pathlib import Path

COMMON = {
    "Amphiprion ocellaris": "Ocellaris clownfish",
    "Amphiprion percula": "Orange clownfish",
    "Chelonia mydas": "Green sea turtle",
    "Hippocampus kuda": "Spotted seahorse",
    "Linckia laevigata": "Blue sea star",
    "Mobula birostris": "Giant oceanic manta ray",
    "Octopus vulgaris": "Common octopus",
    "Paracanthurus hepatus": "Blue tang",
    "Pomacanthus imperator": "Emperor angelfish",
    "Pterois volitans": "Red lionfish",
    "Pterois miles": "Devil firefish",
}

path = Path("data") / "species_info.json"
if not path.parent.exists():
    raise SystemExit("Run this from your project folder (the one that contains the data folder).")

info = json.loads(path.read_text(encoding="utf-8-sig")) if path.exists() else {}
added = updated = 0
for species, common in COMMON.items():
    entry = info.get(species)
    if entry is None:
        info[species] = {"common_name": common, "biology": None, "habitat": None,
                         "ecological_importance": None, "conservation_status": None, "sources": []}
        added += 1
    elif not entry.get("common_name"):
        entry["common_name"] = common
        updated += 1

path.write_text(json.dumps(info, indent=2, ensure_ascii=False), encoding="utf-8")
print(f"Done: {added} species added, {updated} common names filled in, rest left unchanged.")
print("Restart the backend, then hard-refresh the app (Ctrl+Shift+R).")
