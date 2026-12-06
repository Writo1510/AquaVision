"""Build a FIXED test set: open-licensed photos your models were NOT trained on, plus the correct answers.

Run from your project folder with the venv active (needs internet), AFTER training:
    python build_test_set.py --exclude photo_attributions.csv
(photo_attributions.csv is the list of training photos that notebook 02 saves to your Google Drive;
 download it into the project folder. It keeps training photos out of the test set.)

Creates test_set_FIXED/ with ~10 photos per species and ~25 photos of animals the model has never seen
(correct answer: other_marine_organism), plus truth.csv. The folder is made read-only and the script refuses
to overwrite it, so every future model is judged on exactly the same photos.
"""
import argparse
import csv
import io
import json
import os
import random
import stat
import sys
import urllib.parse
import urllib.request
from pathlib import Path

from PIL import Image

UA = "marine-id-testset/0.1 (contact: writoriddho@gmail.com)"
GBIF = "https://api.gbif.org/v1"
DATASET = "50c9509d-22c7-4a22-a47d-8c48425ef4a7"       # iNaturalist research-grade observations on GBIF
LICENSES = ["CC0_1_0", "CC_BY_4_0", "CC_BY_NC_4_0"]
OTHER = "other_marine_organism"

# animals reserved for testing: they must NOT appear in OTHER_SPECIES in notebook 02
UNSUPPORTED = ["Mola mola", "Chromodoris annae", "Pterapogon kauderni", "Labroides dimidiatus",
               "Balistoides conspicillum", "Pseudanthias squamipinnis", "Synchiropus splendidus",
               "Lysmata amboinensis", "Diadema setosum", "Tridacna gigas", "Nautilus pompilius",
               "Epinephelus lanceolatus"]


def fetch(url, binary=False):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=40) as r:
        data = r.read()
    return data if binary else json.loads(data.decode("utf-8"))


def load_species():
    labels = json.loads(Path("models/labels.json").read_text(encoding="utf-8-sig"))
    gp = Path("models/merge_groups.json")
    groups = json.loads(gp.read_text(encoding="utf-8-sig")) if gp.exists() else {}
    names = []
    for label in labels:
        if label == OTHER:
            continue
        for m in groups.get(label, [label]):          # a merged class is tested through its member species
            if m not in names:
                names.append(m)
    return names


def candidates(name, rng, exclude, want):
    match = fetch(f"{GBIF}/species/match?" + urllib.parse.urlencode({"name": name}))
    if match.get("matchType") == "NONE":
        print("  no GBIF match")
        return []
    base = [("taxonKey", match["usageKey"]), ("mediaType", "StillImage"), ("datasetKey", DATASET),
            ("occurrenceStatus", "PRESENT"), ("hasCoordinate", "true")] + [("license", l) for l in LICENSES]
    count = fetch(f"{GBIF}/occurrence/search?" + urllib.parse.urlencode(base + [("limit", 0)])).get("count", 0)
    offset = max(0, count - 300)                       # the END of the list: training used the start
    res = fetch(f"{GBIF}/occurrence/search?" + urllib.parse.urlencode(base + [("limit", 300), ("offset", offset)])).get("results", [])
    res = [o for o in res if str(o.get("key")) not in exclude]
    rng.shuffle(res)
    return res


def save_photo(occ, dest):
    media = (occ.get("media") or [{}])[0]
    original = media.get("identifier")
    if not original:
        return None
    for url in (original.replace("/original.", "/large."), original):
        try:
            img = Image.open(io.BytesIO(fetch(url, binary=True)))
            img.load()
        except Exception:
            continue
        if min(img.size) < 300:
            continue
        img.convert("RGB").save(dest, quality=92)
        return media
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--per-species", type=int, default=10)
    ap.add_argument("--unsupported-per", type=int, default=2)
    ap.add_argument("--exclude", default="", help="photo_attributions.csv from notebook 02 (training photos to avoid)")
    ap.add_argument("--out", default="test_set_FIXED")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--force", action="store_true")
    a = ap.parse_args()

    out = Path(a.out)
    if (out / "truth.csv").exists() and not a.force:
        sys.exit(f"{out} already exists. The test set is meant to stay FIXED; do not rebuild it (use --force only if you truly must).")
    if not Path("models/labels.json").exists():
        sys.exit("models/labels.json not found. Run this from your project folder.")

    exclude = set()
    if a.exclude:
        with open(a.exclude, newline="", encoding="utf-8-sig") as f:
            exclude = {str(r["gbif_key"]) for r in csv.DictReader(f)}
        print(f"Excluding {len(exclude)} training photos.")
    else:
        print("WARNING: no --exclude file given, so a few test photos may also have been used for training.")

    try:
        fetch(f"{GBIF}/species/match?name=Chelonia%20mydas")
    except Exception as e:
        sys.exit(f"Cannot reach GBIF: {e}")

    out.mkdir(exist_ok=True)
    rng = random.Random(a.seed)
    rows = []
    plan = [(n, a.per_species, n) for n in load_species()] + [(n, a.unsupported_per, OTHER) for n in UNSUPPORTED]
    for name, want, truth in plan:
        print(f"{name} (want {want}) ...", end=" ", flush=True)
        try:
            got = 0
            for occ in candidates(name, rng, exclude, want):
                if got >= want:
                    break
                file = f"{name.replace(' ', '_')}_{occ['key']}.jpg"
                media = save_photo(occ, out / file)
                if not media:
                    continue
                d = str(occ.get("eventDate") or "")[:10]
                rows.append({"file": file, "truth": truth, "species_name": name,
                             "lat": occ.get("decimalLatitude"), "lon": occ.get("decimalLongitude"),
                             "date": d if len(d) == 10 and d[4] == "-" else "", "gbif_key": occ["key"],
                             "credit": media.get("rightsHolder") or media.get("creator") or "",
                             "license": media.get("license") or occ.get("license") or ""})
                got += 1
            print(f"{got} saved" + ("" if got >= want else "  <-- fewer than wanted"))
        except Exception as e:
            print(f"failed: {e}")

    with open(out / "truth.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()) if rows else ["file"])
        w.writeheader()
        w.writerows(rows)
    for p in out.iterdir():                            # make the set read-only
        os.chmod(p, stat.S_IREAD)
    n_other = sum(r["truth"] == OTHER for r in rows)
    print(f"\nDone: {len(rows)} photos in {out} ({len(rows) - n_other} supported species, {n_other} unsupported).")
    print("Test it with:   .\\run_tests.ps1 -Folder test_set_FIXED -Out results_model1.csv")
    print("Photos are CC-licensed (credits in truth.csv): fine for testing, do not redistribute.")


main()
