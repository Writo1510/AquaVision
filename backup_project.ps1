# backup_project.ps1
# Zips your marine-id project (code, models, data, frontend, species photos, test set) into a dated backup.
# It leaves out the virtual environment (.venv), which can be rebuilt, and temporary files.
# Run from your project folder:   .\backup_project.ps1
# To save to another drive or folder:   .\backup_project.ps1 -Destination "D:\Backups"
param(
    [string]$Project = (Get-Location).Path,
    [string]$Destination = "$HOME\marine-id-backups"
)
$ErrorActionPreference = "Stop"
if (-not (Test-Path (Join-Path $Project "app\main.py"))) { throw "Run this from your project folder (or pass -Project)." }

New-Item -ItemType Directory -Force -Path $Destination | Out-Null
$stamp = Get-Date -Format "yyyy-MM-dd_HHmm"
$tmp = Join-Path $env:TEMP "marine-id-backup-$stamp"
$zip = Join-Path $Destination "marine-id_$stamp.zip"

Write-Host "Copying project files ..."
robocopy $Project $tmp /E /XD ".venv" "__pycache__" ".git" "backup_before_merge" "backup_before_accuracy" "backup_species_info" /XF "*.pyc" /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copy failed (robocopy exit code $LASTEXITCODE)." }

Write-Host "Compressing ..."
Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $zip -CompressionLevel Optimal
Remove-Item $tmp -Recurse -Force

$mb = [math]::Round((Get-Item $zip).Length / 1MB, 1)
Write-Host "Backup created: $zip ($mb MB)"

# keep only the 10 newest backups
Get-ChildItem $Destination -Filter "marine-id_*.zip" | Sort-Object LastWriteTime -Descending | Select-Object -Skip 10 | Remove-Item -Force

Write-Host ""
Write-Host "Also keep a copy somewhere else (external drive or cloud folder): .\backup_project.ps1 -Destination ""D:\Backups"""
Write-Host "To restore: unzip into a new folder, then rebuild the environment:"
Write-Host "  python -m venv .venv ; .\.venv\Scripts\Activate.ps1 ; pip install -r requirements.txt"
