---
title: AquaVision
sdk: docker
app_port: 8000
pinned: false
---

# AquaVision - Marine Organism Detection & Classification

Upload an underwater photo: the app detects each organism, names the species (or says "Other marine organism"
when unsure), and shows biology, habitat, conservation status, and where the species has been recorded before.

* Backend: FastAPI + ONNX Runtime (CPU), YOLO detector + EfficientNetV2-S classifier
* Frontend: single-page app in `frontend/`
* Species data: `data/species_info.json` (summaries - verify against FishBase / IUCN before relying on them)
* Species photos: iNaturalist observations via GBIF under CC licences; credits in `frontend/species/credits.json`

## Run locally (Windows PowerShell)
```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
uvicorn app.main:app --port 8000      # then open http://127.0.0.1:8000
```

## Public deployment
Set `PUBLIC_MODE=1` (the Dockerfile does) and an `ADMIN_KEY` secret. Visitors can identify photos, but nothing they
upload is stored; saving, history, the observation map, verification and accuracy need the admin key.

## Licences and credits
Code: AGPL-3.0. Training and species photos are CC-licensed iNaturalist observations;
respect each photo's licence and credit (see `frontend/species/credits.json`).