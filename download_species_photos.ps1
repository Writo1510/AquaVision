# download_species_photos.ps1
# Downloads one open-licensed photo per species (from GBIF / iNaturalist) into frontend\species\
# and writes frontend\species\credits.json so the app can show the photographer's credit.
# Run from your project folder (needs internet):   .\download_species_photos.ps1
#   One species again with a different photo:      .\download_species_photos.ps1 -Only "Chelonia mydas" -Skip 3
param(
    [string]$Only = "",
    [int]$Skip = 0
)
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$gbif = "https://api.gbif.org/v1"
$headers = @{ "User-Agent" = "marine-id-photos/0.1 (contact: writoriddho@gmail.com)" }
$datasetKey = "50c9509d-22c7-4a22-a47d-8c48425ef4a7"   # iNaturalist research-grade observations on GBIF
$licenses = "license=CC0_1_0&license=CC_BY_4_0&license=CC_BY_NC_4_0"
$out = "frontend\species"

if (-not (Test-Path "models\labels.json")) { throw "Run this from your project folder (models\labels.json not found)." }
New-Item -ItemType Directory -Force -Path $out | Out-Null

# species names as the app shows them (merged classes use their group name)
$memberToGroup = @{}; $groupMembers = @{}
if (Test-Path "models\merge_groups.json") {
    $g = Get-Content "models\merge_groups.json" -Raw | ConvertFrom-Json
    foreach ($prop in $g.PSObject.Properties) {
        $groupMembers[$prop.Name] = @($prop.Value)
        foreach ($m in @($prop.Value)) { $memberToGroup[$m] = $prop.Name }
    }
}
$names = @()
foreach ($l in @(Get-Content "models\labels.json" -Raw | ConvertFrom-Json)) {
    if ($l -eq "other_marine_organism") { continue }
    $c = $l
    if ($memberToGroup.ContainsKey($l)) { $c = $memberToGroup[$l] }
    if ($names -notcontains $c) { $names += $c }
}
if ($Only) { $names = @($names | Where-Object { $_ -eq $Only }); if ($names.Count -eq 0) { throw "'$Only' is not one of your species." } }

# keep credits from earlier runs
$credits = @{}
$credFile = Join-Path $out "credits.json"
if (Test-Path $credFile) {
    $old = Get-Content $credFile -Raw | ConvertFrom-Json
    foreach ($prop in $old.PSObject.Properties) { $credits[$prop.Name] = $prop.Value }
}

foreach ($name in $names) {
    $lookup = $name
    if ($groupMembers.ContainsKey($name)) { $lookup = $groupMembers[$name][0] }   # merged class: use its first member
    Write-Host "$name ..." -NoNewline

    $match = Invoke-RestMethod -Uri ("$gbif/species/match?name=" + [uri]::EscapeDataString($lookup)) -Headers $headers
    if ($match.matchType -eq "NONE") { Write-Host " no GBIF match"; continue }
    $key = $match.usageKey

    $url = "$gbif/occurrence/search?taxonKey=$key&mediaType=StillImage&datasetKey=$datasetKey&occurrenceStatus=PRESENT&$licenses&limit=20&offset=$Skip"
    $results = (Invoke-RestMethod -Uri $url -Headers $headers).results

    $saved = $false
    $lastErr = ""
    $nResults = @($results).Count
    foreach ($occ in $results) {
        if (-not $occ.media -or -not $occ.media[0].identifier) { continue }
        $original = $occ.media[0].identifier
        $large = $original -replace "/original\.", "/large."
        $file = ($name -replace " ", "_") + ".jpg"
        $dest = Join-Path $out $file

        $ok = $false
        foreach ($try in @($large, $original)) {          # try the 1024 px version, then the original
            try {
                Invoke-WebRequest -Uri $try -OutFile $dest -Headers $headers -UseBasicParsing
                if ((Get-Item $dest).Length -ge 20000) { $ok = $true; break }
            } catch { $lastErr = $_.Exception.Message }
        }
        if (-not $ok) { if (Test-Path $dest) { Remove-Item $dest }; continue }

        $credits[$name] = [PSCustomObject]@{
            credit  = $occ.media[0].rightsHolder
            license = $occ.media[0].license
            url     = "https://www.gbif.org/occurrence/$($occ.key)"
            source  = "GBIF / iNaturalist"
        }
        Write-Host " saved $file"
        $saved = $true
        break
    }
    if (-not $saved) { Write-Host " NO PHOTO SAVED ($nResults candidates from GBIF; last download error: $lastErr)" }
}

$credits | ConvertTo-Json -Depth 4 | Set-Content -Path $credFile -Encoding UTF8
Write-Host ""
Write-Host "Done. Photos are in $out ; refresh the app (Ctrl+Shift+R)."
Write-Host "Photos are CC-licensed: the app shows the credit in each species' detail panel. Keep credits.json with them."
