# AquaVision: Marine Organism Detection & Classification

Upload an underwater photo. AquaVision finds every organism in it, names the species (or honestly says
**"Other marine organism"** when it does not recognise the animal), and shows its biology, habitat, conservation
status and where it has been recorded before.

![Dashboard](docs/screenshots/dashboard.png)

## Highlights

- **Multiple organisms per photo**, each drawn with its own box, confidence and species card
- **Honest about uncertainty:** unclear images are flagged, look-alike species are reported at genus level,
  and unfamiliar animals become "Other marine organism" instead of a wrong species name
- **Species information** with taxonomy, habitat, distribution, diet, ecology and conservation status, with links to verify
- **Location-aware:** species never recorded near the photo's location are down-weighted using GBIF records
- **Map** of saved observations plus where each species has been recorded before
- **Verification workflow and accuracy dashboard** to compare predictions with confirmed identifications
- **Public mode:** visitors' photos are never stored; admin features need a key

## Screenshots

**Detection results**: boxes, confidence, species cards and a detail panel

![Detection results](docs/screenshots/results.png)

**Marine species library**

![Species library](docs/screenshots/library.png)

<!-- After retaking the accuracy screenshot, remove this comment line and the closing marker:
**Accuracy dashboard**

![Accuracy dashboard](docs/screenshots/analytics.png)
-->

## How it works

1. **Browser app** (`frontend/`, a single-page app) sends the photo to the **FastAPI backend** (`app/`).
2. The backend checks image quality, runs a **YOLO detector** (ONNX) to find each organism, then classifies every crop
   with an **EfficientNetV2-S** model (ONNX); both run on CPU through ONNX Runtime.
3. Predictions are adjusted with a **GBIF location prior**, passed through confidence rules (species / genus level /
   uncertain / other), and enriched with species data (curated text, WoRMS, Wikipedia). Observations are stored in SQLite.

## Results

Evaluated on a **fixed, held-out test set** of open-licensed iNaturalist photos that were never used for training:
supported species, plus animals the model has never seen (the correct answer for those is "Other marine organism").
The first two rows are the same model with different confidence thresholds.

<!-- RESULTS:START -->
| Model | Exactly right | Right or cautious | Serious errors | Unseen animals answered "Other" | Unseen animals wrongly named |
|---|---|---|---|---|---|
| Model 2, default thresholds (n=67) | n/a | 83.6% | 11.9% | 15.4% | n/a |
| Model 2, tuned thresholds: HIGH 0.90 / LOW 0.60 (n=67) | 82.1% | 91.0% | 4.5% | 30.8% | 23.1% |
| **Current model**, HIGH 0.90 / LOW 0.60 (n=67) | 74.6% | 94.0% | 3.0% | 23.1% | 15.4% |
<!-- RESULTS:END -->

*Exactly right* = correct species, or "Other" for an unseen animal. *Right or cautious* also counts honest
"not sure" and genus-level answers. *Serious errors* = confident wrong answers, including naming a species for an
animal the model does not know. Only photos with a single detected animal were verified (67: 54 of supported species,
13 of unseen animals), so treat the figures as indicative rather than precise.

## Quick start (Windows PowerShell)

```powershell
git lfs install
git clone https://github.com/YOUR-USERNAME/aquavision.git
cd aquavision
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
uvicorn app.main:app --port 8000
```

Open <http://127.0.0.1:8000>. Model files are stored with Git LFS.

## Deployment

A `Dockerfile` is included. `deploy/oracle_setup.sh` installs Docker and serves the app over HTTPS on an Oracle Cloud
Always Free VM. In public mode (`PUBLIC_MODE=1`, or set `ADMIN_KEY`) visitors can identify photos but nothing they
upload is stored; saving, history, the observation map, verification and accuracy need the admin key.

## Training

Models were trained in Google Colab (`notebooks/01_train_detector.ipynb`, `notebooks/02_train_classifier.ipynb`)
on open data: a Roboflow underwater dataset for the detector and iNaturalist research-grade photos from GBIF for the
classifier, including look-alike species so the model learns "similar is not the same".

## Limitations

- Identifications can be wrong. Do not rely on them for safety decisions, such as handling venomous animals.
- The test set is small; accuracy on photos unlike iNaturalist images (for example aquarium or dive photos) may differ.
- Species descriptions are general summaries. Check them against FishBase and the IUCN Red List before relying on them.

## Licences and credits

Code: add your chosen licence here.

- Training and species photos are CC-licensed iNaturalist observations obtained through GBIF; each photo's credit and
  licence are in `frontend/species/credits.json`. Respect those licences (some are non-commercial).
- Detector built with [Ultralytics YOLO](https://github.com/ultralytics/ultralytics) (AGPL-3.0).
- Occurrence data: [GBIF](https://www.gbif.org). Taxonomy: [WoRMS](https://www.marinespecies.org). Map tiles: OpenStreetMap contributors.
