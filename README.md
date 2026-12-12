# AquaVision: Marine Organism Detection & Classification

Upload an underwater photo. AquaVision finds every organism in it, names the species, and shows its biology,
habitat, conservation status and where it has been recorded before.

**Live demo:** <https://aquavision-ten.vercel.app> (the server sleeps when idle, so the first load can take up to a minute)

![Dashboard](docs/screenshots/dashboard.png)

## Highlights

- **Multiple organisms per photo**, each with its own bounding box, confidence score and species card
- **Honest about uncertainty:** unclear photos are flagged, look-alike species are reported at genus level,
  and low-confidence results are labelled "Possibly ..." instead of stated as fact
- **Species information:** taxonomy, habitat, distribution, diet, ecology and conservation status, with links to verify
- **Location-aware:** species never recorded near the photo's location are down-weighted using GBIF records
- **Observation map** showing saved observations and where each species has been recorded before
- **Verification workflow and accuracy dashboard** to compare predictions with confirmed identifications
- **Public mode:** visitors' photos are never stored; admin features need a key

## Screenshots

**Detection results**: bounding boxes, confidence and species cards

![Detection results](docs/screenshots/results.png)

**Marine species library**

![Species library](docs/screenshots/library.png)

<!-- After retaking the accuracy screenshot, remove this comment line and the closing marker:
**Accuracy dashboard**

![Accuracy dashboard](docs/screenshots/analytics.png)
-->

## How it works

1. The **browser app** (`frontend/`, a single-page app) sends the photo to the **FastAPI backend** (`app/`).
2. The backend checks image quality, runs a **YOLO detector** (ONNX) to find each organism, then classifies every
   crop with an **EfficientNetV2-S** model (ONNX). Both models run on CPU through ONNX Runtime.
3. Predictions are adjusted with a **GBIF location prior**, passed through confidence rules (species, genus level or
   uncertain), and enriched with species data (curated text, WoRMS, Wikipedia). Observations are stored in SQLite.

## Results

Evaluated on a **fixed, held-out test set** of open-licensed iNaturalist photos that were never used for training.
The first two rows are the same model with different confidence thresholds.

<!-- RESULTS:START -->
| Model | Exactly right | Right or cautious | Serious errors |
|---|---|---|---|
| Model 2, default thresholds (n=67) | n/a | 83.6% | 11.9% |
| Model 2, tuned thresholds: HIGH 0.90 / LOW 0.60 (n=67) | 82.1% | 91.0% | 4.5% |
<!-- RESULTS:END -->

*Exactly right* = the correct species. *Right or cautious* also counts honest "not sure" and genus-level answers.
*Serious errors* = confident wrong answers. Only photos with a single detected animal were verified (67 photos),
so treat the figures as indicative rather than precise.

## Quick start (Windows PowerShell)

```powershell
git lfs install
git clone https://github.com/Writo1510/AquaVision.git
cd AquaVision
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
uvicorn app.main:app --port 8000
```

Open <http://127.0.0.1:8000>. Model files are stored with Git LFS.

## Deployment (Render + Vercel)

The **backend** runs on [Render](https://render.com) as a Docker web service, and the **frontend** is served as a
static site by [Vercel](https://vercel.com). Both redeploy automatically on every push to `main`.

**Backend on Render**
1. Create a **Web Service** from this repository and set the language to **Docker** (the `Dockerfile` is included).
2. Choose an instance with about 2 GB of RAM. The two ONNX models and OpenCV need more than the smallest plans offer.
3. Set the environment variables:
   - `ADMIN_KEY`: a long secret. Admin features (saving, history, map data, verification, accuracy) need it.
   - `CORS_ORIGINS`: the exact address of your Vercel site, for example `https://your-project.vercel.app`
     (no trailing slash; separate several addresses with commas).
4. Set the **Health Check Path** to `/health`.

**Frontend on Vercel**
1. Import the repository as a new project, with **Root Directory** set to `frontend` and **Framework Preset** set to
   **Other**. No build step is needed.
2. Put your Render address in `frontend/config.js`:
   ```js
   window.API_BASE = "https://your-service.onrender.com";
   ```
   then commit and push.

In public mode (`PUBLIC_MODE=1`, the default in the `Dockerfile`) visitors can identify photos, browse species and see
GBIF records, but nothing they upload is stored. Rate limiting is applied to the identify endpoint.
Free Render instances sleep when idle, so the first visit after a quiet period can take up to a minute.

## Training

Models were trained in Google Colab (`notebooks/01_train_detector.ipynb`, `notebooks/02_train_classifier.ipynb`) on
open data: a Roboflow underwater dataset for the detector and iNaturalist research-grade photos from GBIF for the
classifier. Confidence is calibrated with temperature scaling, and decision thresholds were tuned offline on the test results.

## Limitations

- Identifications can be wrong. Do not rely on them for safety decisions, such as handling venomous animals.
- The test set is small. Accuracy on photos unlike iNaturalist images (for example aquarium or dive photos) may differ.
- Species descriptions are general summaries. Check them against FishBase and the IUCN Red List before relying on them.

## Licences and credits

Code: AGPL-3.0.

- Training and species photos are CC-licensed iNaturalist observations obtained through GBIF; each photo's credit and
  licence are in `frontend/species/credits.json`. Respect those licences (some are non-commercial). Screenshots use
  CC-licensed iNaturalist photos.
- Detector built with [Ultralytics YOLO](https://github.com/ultralytics/ultralytics) (AGPL-3.0).
- Occurrence data: [GBIF](https://www.gbif.org). Taxonomy: [WoRMS](https://www.marinespecies.org). Map tiles: OpenStreetMap contributors.
