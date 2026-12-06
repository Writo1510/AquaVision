# run_tests.ps1
# Sends every photo in test_photos to your running API, compares with the known answers,
# and (optionally) records each answer as a "verified" observation so /api/accuracy has data.
# Start the server first (uvicorn in another window), then:  .\run_tests.ps1
param(
    [string]$Api = "http://127.0.0.1:8000",
    [string]$Folder = "test_photos",
    [bool]$UseLocation = $true,     # send each photo's GPS (tests the map + location prior). Use $false to test the image alone.
    [bool]$AutoVerify = $true       # mark each result verified with the known answer
)
$ErrorActionPreference = "Stop"

$truthFile = Join-Path $Folder "truth.csv"
if (-not (Test-Path $truthFile)) { throw "Run .\download_test_photos.ps1 first." }
try { Invoke-RestMethod "$Api/health" | Out-Null } catch { throw "Cannot reach the server at $Api. Start uvicorn first." }

# Merged classes (models\merge_groups.json): "Pterois miles" counts as "Pterois volitans-miles complex"
$memberToGroup = @{}
$groupsFile = "models\merge_groups.json"
if (Test-Path $groupsFile) {
    $g = Get-Content $groupsFile -Raw | ConvertFrom-Json
    foreach ($prop in $g.PSObject.Properties) {
        foreach ($m in @($prop.Value)) { $memberToGroup[$m] = $prop.Name }
    }
}
function Get-Canonical($label) {
    if ($memberToGroup.ContainsKey($label)) { return $memberToGroup[$label] }
    return $label
}

function Get-Outcome($truth, $d, $imageStatus) {
    if ($imageStatus -ne "ok") { return "no result ($imageStatus)" }
    $otherTruth = ($truth -eq "other_marine_organism")
    switch ($d.status) {
        "species" {
            if ($d.species -eq $truth) { return "correct" }
            if ($otherTruth) { return "false ID (named an unsupported species)" }
            return "wrong species"
        }
        "genus_level" {
            if ((-not $otherTruth) -and ($d.genus -eq $truth.Split(" ")[0])) { return "genus level (ok)" }
            return "genus level (wrong)"
        }
        "other_marine_organism" {
            if ($otherTruth) { return "correct" }
            return "missed (called 'other')"
        }
        "low_confidence" {
            if ($otherTruth) { return "uncertain (did not name it, ok)" }
            if ($d.candidates[0].species -eq $truth) { return "uncertain (top guess right)" }
            return "uncertain (top guess wrong)"
        }
    }
    return "unknown"
}

$rows = Import-Csv $truthFile
$results = @()
$i = 0
foreach ($row in $rows) {
    $i++
    $path = (Resolve-Path (Join-Path $Folder $row.file)).Path
    $curlArgs = @("-s", "--max-time", "180", "-F", "file=@$path")
    if ($UseLocation -and $row.lat -and $row.lon) { $curlArgs += @("-F", "lat=$($row.lat)", "-F", "lon=$($row.lon)") }
    if ($row.date) { $curlArgs += @("-F", "observed_at=$($row.date)") }
    $curlArgs += "$Api/api/identify"

    Write-Host ("[{0}/{1}] {2}" -f $i, $rows.Count, $row.file)
    $raw = (& curl.exe @curlArgs) -join ""
    try { $r = $raw | ConvertFrom-Json } catch { Write-Host "   bad response: $raw"; continue }
    if ($r.detail) { Write-Host "   server said: $($r.detail)"; continue }

    $dets = @($r.detections)
    $d = $null
    if ($dets.Count -gt 0) { $d = $dets[0] }

    $predicted = "-"; $conf = ""; $status = $r.image_status
    if ($d) {
        $status = $d.status
        $conf = [math]::Round($d.confidence, 2)
        switch ($d.status) {
            "species"               { $predicted = $d.species }
            "genus_level"           { $predicted = $d.label }
            "low_confidence"        { $predicted = "? " + $d.candidates[0].species }
            "other_marine_organism" { $predicted = "other organism" }
        }
    }

    $truthLabel = Get-Canonical $row.truth
    $outcome = Get-Outcome $truthLabel $d $r.image_status

    # Record the known answer as the verified label (only when exactly one animal was found)
    if ($AutoVerify -and $r.observation_id -and $dets.Count -eq 1 -and $d.id) {
        $body = @{ verified_label = $truthLabel; verified_by = "test-script" } | ConvertTo-Json
        Invoke-RestMethod -Method Patch -Uri "$Api/api/detections/$($d.id)/verify" -ContentType "application/json" -Body $body | Out-Null
    }

    $results += [PSCustomObject]@{
        File = $row.file; Truth = $truthLabel; Predicted = $predicted; Status = $status
        Conf = $conf; Animals = $dets.Count; Outcome = $outcome
    }
}

Write-Host ""
$results | Format-Table File, Truth, Predicted, Status, Conf, Animals, Outcome -AutoSize
Write-Host "---- Summary ----"
$results | Group-Object Outcome | Sort-Object Count -Descending | Format-Table @{n="Outcome";e={$_.Name}}, Count -AutoSize
$good = @($results | Where-Object { $_.Outcome -in @("correct", "genus level (ok)", "uncertain (did not name it, ok)") }).Count
Write-Host ("Right or safely uncertain: {0} of {1}" -f $good, $results.Count)

$results | Export-Csv -Path "test_results.csv" -NoTypeInformation -Encoding UTF8
Write-Host "Saved test_results.csv"

if ($AutoVerify) {
    Write-Host ""
    Write-Host "---- /api/accuracy ----"
    Invoke-RestMethod "$Api/api/accuracy" | ConvertTo-Json -Depth 6
}
