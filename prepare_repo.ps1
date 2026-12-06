# prepare_repo.ps1 - writes the files GitHub and the host need: .gitignore, .gitattributes, .dockerignore, Dockerfile, README.md
# Run from your project folder:   .\prepare_repo.ps1
$ErrorActionPreference = "Stop"
if (-not (Test-Path ".\app\main.py")) { throw "Run this from your project folder (the one containing the app folder)." }
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Put([string]$Name, [string]$Text) {
    $full = Join-Path (Get-Location).Path $Name
    if (Test-Path $full) { Copy-Item $full "$full.bak" -Force }
    [System.IO.File]::WriteAllText($full, $Text, $utf8)
    Write-Host "  wrote $Name"
}

Put ".gitignore" @'
.venv/
__pycache__/
*.pyc
.env
# your data and test material stay on your machine (the backup script covers them)
data/*.db
data/uploads/
data/test_uploads/
test_set_FIXED/
test_photos/
test_images/
models_archive/
backup_*/
results_*.csv
test_results.csv
*.zip
*.pt
*.bak
'@

Put ".gitattributes" @'
*.onnx filter=lfs diff=lfs merge=lfs -text
'@

Put ".dockerignore" @'
.venv
.git
__pycache__
*.pyc
data/*.db
data/uploads
data/test_uploads
test_set_FIXED
test_photos
models_archive
backup_*
*.zip
*.pt
'@

Put "Dockerfile" @'
FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
RUN useradd -m -u 1000 user
USER user
ENV PATH="/home/user/.local/bin:$PATH"
WORKDIR /home/user/app
COPY --chown=user requirements.txt .
RUN pip install --user -r requirements.txt
COPY --chown=user . .
RUN mkdir -p data/uploads
# locked-down by default: visitors cannot save, list, verify or delete anything. Set ADMIN_KEY as a secret to unlock for yourself.
ENV PUBLIC_MODE=1 PORT=8000
EXPOSE 8000
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
'@

Put "README.md" @'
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
Code: add your chosen licence here. Training and species photos are CC-licensed iNaturalist observations;
respect each photo's licence and credit (see `frontend/species/credits.json`).
'@
Write-Host ""
Write-Host "Done. Existing files were kept as .bak copies. Next: GitHub steps."
