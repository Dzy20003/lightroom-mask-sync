param([Parameter(Mandatory = $true)][string]$Ref)
$ErrorActionPreference = 'Stop'
$py = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'
if (-not (Test-Path $py)) { throw "venv missing: $py" }
$frames = Join-Path $env:TEMP 'lrmask_frames'
if (-not (Test-Path (Join-Path $frames 'manifest.txt'))) { throw 'no exported frames - run 0 Export JPG frames in Lightroom first' }
Write-Host '[1/3] reading reference hint point...' -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
$line = & $py (Join-Path $PSScriptRoot 'ref_point.py') ($Ref -replace '\.[^.]+$', '') 2>&1 | Where-Object { $_ -is [string] }
$ErrorActionPreference = 'Stop'
if ("$line" -match 'NO_MASK|NO_OBJECT_MASK') { throw "reference frame $Ref has no object mask - create one in Lightroom first" }
$parts = ("$line").Trim().Split(' ')
$point = "$($parts[0]),$($parts[1])"
Write-Host "      point = $point  (dab bbox $($parts[2]))"
Write-Host '[2/3] SAM 2.1 tracking on CPU (~2 s/frame)...' -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
$log = & $py (Join-Path $PSScriptRoot 'track_frames.py') --ref $Ref --point $point 2>&1
$ErrorActionPreference = 'Stop'
$log | ForEach-Object { "$_" } | Where-Object { $_ -notmatch 'it/s|RemoteException|propagate in video|Warning|cannot import name|Skipping the post|pred_masks|fill_holes|^\s*$' } | ForEach-Object { Write-Host "      $_" }
Write-Host '[3/3] done, hints.txt written to the plugin folder.' -ForegroundColor Green
Write-Host 'Next: in Lightroom select the group (reference frame primary) > Plug-in Extras > 2 Write Hint > click the warning icon on each photo.' -ForegroundColor Yellow
