"""Download one open-licensed photo per species (GBIF / iNaturalist) into frontend/species/
and write frontend/species/credits.json so the app can show the photographer's credit.

Run from your project folder with the virtual environment active:
    python download_species_photos.py
One species again, with a different photo:
    python download_species_photos.py --only "Chelonia mydas" --skip 3
"""
import argparse
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

UA = "marine-id-photos/0.1 (contact: writoriddho@gmail.com)"
GBIF = "https://api.gbif.org/v1"
DATASET = "50c9509d-22c7-4a22-a47d-8c48425ef4a7"      # iNaturalist research-grade observations on GBIF
LICENSES = ["CC0_1_0", "CC_BY_4_0", "CC_BY_NC_4_0"]
OTHER = "other_marine_organism"

ROOT = Path.cwd()
OUT = ROOT / "frontend" / "species"


def fetch(url: str, binary: bool = False):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=40) as resp:
        data = resp.read()
    return data if binary else json.loads(data.decode("utf-8"))


def species_names() -> tuple[list[str], dict[str, list[str]]]:
    labels_file = ROOT / "models" / "labels.json"
    if not labels_file.exists():
        sys.exit("models/labels.json not found. Run this from your project folder (the one that contains models and frontend).")
    labels = json.loads(labels_file.read_text(encoding="utf-8-sig"))

    groups: dict[str, list[str]] = {}
    groups_file = ROOT / "models" / "merge_groups.json"
    if groups_file.exists():
        groups = json.loads(groups_file.read_text(encoding="utf-8-sig"))
    member_to_group = {m: g for g, members in groups.items() for m in members}

    names: list[str] = []
    for label in labels:
        if label == OTHER:
            continue
        name = member_to_group.get(label, label)
        if name not in names:
            names.append(name)
    return names, groups


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="", help="download just this species")
    ap.add_argument("--skip", type=int, default=0, help="skip the first N candidate photos")
    args = ap.parse_args()

    names, groups = species_names()
    if args.only:
        names = [n for n in names if n == args.only]
        if not names:
            sys.exit(f"'{args.only}' is not one of your species.")

    try:                                   # connectivity check, with a clear message if it fails
        fetch(f"{GBIF}/species/match?name=Chelonia%20mydas")
    except Exception as e:
        sys.exit(f"Cannot reach GBIF: {e}\nCheck your internet connection, VPN, proxy or firewall.")

    OUT.mkdir(parents=True, exist_ok=True)
    cred_file = OUT / "credits.json"
    credits = json.loads(cred_file.read_text(encoding="utf-8-sig")) if cred_file.exists() else {}

    for name in names:
        lookup = groups[name][0] if name in groups else name       # merged class: use its first member
        print(f"{name} ... ", end="", flush=True)
        last_err = ""
        try:
            match = fetch(f"{GBIF}/species/match?" + urllib.parse.urlencode({"name": lookup}))
            if match.get("matchType") == "NONE":
                print("no GBIF match")
                continue
            params = [("taxonKey", match["usageKey"]), ("mediaType", "StillImage"), ("datasetKey", DATASET),
                      ("occurrenceStatus", "PRESENT"), ("limit", 20), ("offset", args.skip)]
            params += [("license", lic) for lic in LICENSES]
            results = fetch(f"{GBIF}/occurrence/search?" + urllib.parse.urlencode(params)).get("results", [])
        except Exception as e:
            print(f"GBIF request failed: {e}")
            continue

        saved = False
        for occ in results:
            media = (occ.get("media") or [{}])[0]
            original = media.get("identifier")
            if not original:
                continue
            for url in (original.replace("/original.", "/large."), original):   # 1024 px first, then the original
                try:
                    data = fetch(url, binary=True)
                except Exception as e:
                    last_err = str(e)
                    continue
                if len(data) < 20000 or data[:1] == b"<":                  # too small, or an HTML error page
                    continue
                (OUT / (name.replace(" ", "_") + ".jpg")).write_bytes(data)
                credits[name] = {
                    "credit": media.get("rightsHolder") or media.get("creator"),
                    "license": media.get("license") or occ.get("license"),
                    "url": f"https://www.gbif.org/occurrence/{occ['key']}",
                    "source": "GBIF / iNaturalist",
                }
                saved = True
                break
            if saved:
                break
        print("saved" if saved else f"NO PHOTO SAVED ({len(results)} candidates from GBIF; last download error: {last_err or 'none'})")

    cred_file.write_text(json.dumps(credits, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\nDone. Photos are in {OUT}. Refresh the app with Ctrl+Shift+R.")


if __name__ == "__main__":
    main()
