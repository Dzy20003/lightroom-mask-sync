# Download torch/torchvision CUDA wheels with parallel ranged requests.
# Parts are resumable: existing .bin is extended from a .tmp continuation.
param([int]$Parts = 12)

$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot 'wheels'
$tmp = Join-Path $dir 'parts'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

$targets = @(
  @{ name = 'torch';       url = 'https://mirrors.aliyun.com/pytorch-wheels/cu126/torch-2.7.0%2Bcu126-cp312-cp312-win_amd64.whl';       file = 'torch-2.7.0+cu126-cp312-cp312-win_amd64.whl' },
  @{ name = 'torchvision'; url = 'https://mirrors.aliyun.com/pytorch-wheels/cu126/torchvision-0.22.0%2Bcu126-cp312-cp312-win_amd64.whl'; file = 'torchvision-0.22.0+cu126-cp312-cp312-win_amd64.whl' }
)

foreach ($t in $targets) {
  $outFile = Join-Path $dir $t.file
  if ((Test-Path $outFile) -and (Get-Item $outFile).Length -gt 1MB) { Write-Host ('[skip] ' + $t.name); continue }

  $head = curl.exe -sIL $t.url | Select-String -Pattern '^content-length' | Select-Object -Last 1
  $total = [int64]($head.Line -replace '[^0-9]', '')
  $chunk = [math]::Ceiling($total / $Parts)
  Write-Host ('[' + $t.name + '] ' + [math]::Round($total/1MB,1) + ' MB, ' + $Parts + ' parts')

  $jobs = @()
  for ($i = 0; $i -lt $Parts; $i++) {
    $start = $i * $chunk
    if ($start -ge $total) { break }
    $end = [math]::Min($start + $chunk - 1, $total - 1)
    $want = $end - $start + 1
    $bin = Join-Path $tmp ($t.name + '.' + $i + '.bin')
    $have = 0
    if (Test-Path $bin) { $have = (Get-Item $bin).Length }
    if ($have -ge $want) { continue }
    $from = $start + $have
    $to = $end
    $partFile = Join-Path $tmp ($t.name + '.' + $i + '.tmp')
    $jobs += Start-Process -PassThru -NoNewWindow -FilePath curl.exe -ArgumentList @(
      '-sL', '--retry', '10', '--retry-delay', '3', '--max-time', '3600',
      '--speed-limit', '40000', '--speed-time', '45',
      '-r', ($from.ToString() + '-' + $to.ToString()), '-o', $partFile, $t.url)
  }
  $jobs | Wait-Process
  Write-Host ('[' + $t.name + '] parts fetched')

  for ($i = 0; $i -lt $Parts; $i++) {
    $bin = Join-Path $tmp ($t.name + '.' + $i + '.bin')
    $partFile = Join-Path $tmp ($t.name + '.' + $i + '.tmp')
    if (Test-Path $partFile) {
      if ((Get-Item $partFile).Length -gt 0) { cmd /c ('copy /b "' + $bin + '+' + $partFile + '" "' + $bin + '"') | Out-Null }
      Remove-Item $partFile -Force
    }
  }

  $sum = (Get-ChildItem $tmp -Filter ($t.name + '.*.bin') | Measure-Object Length -Sum).Sum
  Write-Host ('[' + $t.name + '] assembled ' + [math]::Round($sum/1MB,1) + ' MB of ' + [math]::Round($total/1MB,1))
  if ($sum -ne $total) { throw ('size mismatch for ' + $t.name) }

  $list = Get-ChildItem $tmp -Filter ($t.name + '.*.bin') | Sort-Object { [int]($_.Name -split '\.')[1] } | ForEach-Object { $_.FullName }
  cmd /c ('copy /b ' + ($list -join '+') + ' "' + $outFile + '"') | Out-Null
  Write-Host ('[' + $t.name + '] -> ' + $outFile)
}

Write-Host 'DONE'
