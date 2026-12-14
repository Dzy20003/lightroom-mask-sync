# Download the CUDA torch wheel (resumable), swap it in, verify, report.
$ErrorActionPreference = 'Continue'
$dir = Join-Path $PSScriptRoot 'wheels'
$status = Join-Path $env:TEMP 'gpu_install_status.txt'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$py = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'

function Note($s) {
  $line = ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $s)
  Write-Host $line
  Add-Content -Path $status -Value $line -Encoding UTF8
}

Remove-Item $status -ErrorAction SilentlyContinue
Note 'start'

$whl = Join-Path $dir 'torch-2.7.0+cu126-cp312-cp312-win_amd64.whl'
$tv  = Join-Path $dir 'torchvision-0.22.0+cu126-cp312-cp312-win_amd64.whl'
$torchUrl = 'https://mirrors.aliyun.com/pytorch-wheels/cu126/torch-2.7.0%2Bcu126-cp312-cp312-win_amd64.whl'
$tvUrl    = 'https://mirrors.aliyun.com/pytorch-wheels/cu126/torchvision-0.22.0%2Bcu126-cp312-cp312-win_amd64.whl'
$torchSize = 2770227048

Get-Process curl -ErrorAction SilentlyContinue | Stop-Process -Force

function Fetch($url, $out, $want) {
  for ($i = 0; $i -lt 60; $i++) {
    $have = 0
    if (Test-Path $out) { $have = (Get-Item $out).Length }
    if ($want -gt 0 -and $have -ge $want) { return $true }
    curl.exe -L -C - --retry 8 --retry-delay 3 --speed-limit 20000 --speed-time 45 --max-time 3600 -o $out $url 2>$null
    $now = 0
    if (Test-Path $out) { $now = (Get-Item $out).Length }
    Note ('fetch {0}: {1:N0} MB' -f (Split-Path $out -Leaf), ($now/1MB))
    if ($want -gt 0 -and $now -ge $want) { return $true }
  }
  return $false
}

if (-not (Fetch $torchUrl $whl $torchSize)) { Note 'FAILED torch download'; exit 1 }
Note ('torch wheel {0:N0} MB' -f ((Get-Item $whl).Length/1MB))

if (-not (Fetch $tvUrl $tv 0)) { Note 'WARN torchvision download failed' }

Note 'uninstalling cpu torch'
& $py -m pip uninstall -y torch torchvision 2>&1 | Out-Null

Note 'installing cuda torch'
& $py -m pip install --no-input --no-deps $whl 2>&1 | Select-String -Pattern 'Successfully|ERROR' | ForEach-Object { Note $_.Line }
if (Test-Path $tv) {
  & $py -m pip install --no-input --no-deps $tv 2>&1 | Select-String -Pattern 'Successfully|ERROR' | ForEach-Object { Note $_.Line }
}

Note 'verifying'
$chk = & $py -c "import torch, sam2; print('TORCH', torch.__version__); print('CUDA', torch.cuda.is_available()); print('DEV', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'none')" 2>&1
$chk | ForEach-Object { Note $_ }
if ($chk -match 'CUDA True') { Note 'OK gpu ready' } else { Note 'PROBLEM cuda not available' }
