<#
  跑一组：读 0 Export 写下的 refpoint.txt -> SAM 2.1 追踪 -> 写 hints.txt
  用法：  .\跑一组.ps1              参考帧与坐标自动取（推荐）
          .\跑一组.ps1 -Ref "x.dng"  强制指定参考帧，坐标改读目录
#>
param([string]$Ref = "")

$py = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'
if (-not (Test-Path $py)) { throw "venv 不存在: $py" }

$frames = Join-Path $env:TEMP 'lrmask_frames'
$manifest = Join-Path $frames 'manifest.txt'
if (-not (Test-Path $manifest)) {
  throw "找不到导出帧。先在 Lightroom 里执行 图库 > 增效工具 > 0 Export JPG frames"
}
$frameCount = @(Get-Content $manifest -Encoding UTF8 | Where-Object { $_ -notmatch '^SKIP' }).Count

if ($Ref -eq "") {
  $rp = Join-Path $frames 'refpoint.txt'
  if (-not (Test-Path $rp)) { throw "找不到 refpoint.txt，请重新执行一次 0 Export JPG frames" }
  $lines = @(Get-Content $rp -Encoding UTF8)
  if ($lines.Count -lt 2) { throw "refpoint.txt 内容不完整" }
  $Ref = $lines[0].Trim()
  $point = ($lines[1].Trim() -replace '\s+', ',')
  $src = 'Lightroom 导出时写入'
} else {
  Write-Host "[1/3] 指定参考帧，回退读目录取提示点..." -ForegroundColor Cyan
  $line = & $py (Join-Path $PSScriptRoot 'ref_point.py') ($Ref -replace '\.[^.]+$', '')
  if ($line -match 'NO_MASK|NO_OBJECT_MASK') { throw "参考帧 $Ref 没有对象蒙版" }
  $p = $line.Trim().Split(' ')
  $point = "$($p[0]),$($p[1])"
  $src = '目录副本'
}

Write-Host "参考帧: $Ref" -ForegroundColor Cyan
Write-Host "提示点: $point  （$src）"
Write-Host "待追踪: $($frameCount - 1) 帧" -ForegroundColor Cyan
Write-Host "[2/3] SAM 2.1 追踪中（CPU，约 2 秒/帧）..." -ForegroundColor Cyan

$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$out = & $py (Join-Path $PSScriptRoot 'track_frames.py') --ref $Ref --point $point 2>&1
$code = $LASTEXITCODE
$ErrorActionPreference = $prev

$out | Where-Object {
  "$_" -notmatch 'it/s|%\||UserWarning|Skipping the post|pred_masks|python.exe :|^\s*$|~~'
} | ForEach-Object { Write-Host "      $_" }

if ($code -ne 0) { throw "追踪失败，退出码 $code" }

Write-Host "[3/3] 完成。" -ForegroundColor Green
Write-Host ""
Write-Host "接下来在 Lightroom 里：" -ForegroundColor Yellow
Write-Host "  1. 选中整组，主选 $Ref"
Write-Host "  2. 图库 > 增效工具 > 2 Write Hint"
Write-Host "  3. 每张点一次 ⚠ 更新 AI 设置"
