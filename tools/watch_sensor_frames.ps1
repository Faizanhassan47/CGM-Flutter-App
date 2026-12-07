# Live-ish view of what the CGM sensor sends, from Flutter console output.
# Usage (while flutter run is printing logs):
#   1) flutter run 2>&1 | Tee-Object -FilePath flutter_ble.log
#   2) In another terminal:
#      powershell -File tools/watch_sensor_frames.ps1
# Or pipe:
#   Get-Content flutter_ble.log -Wait -Tail 50 | python tools/decode_sensor_frame.py --watch

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $PSScriptRoot "decode_sensor_frame.py"))) {
  Write-Error "decode_sensor_frame.py not found next to this script"
}

$log = Join-Path $root "flutter_ble.log"
Write-Host "Watching $log (create it with: flutter run 2>&1 | Tee-Object -FilePath flutter_ble.log)"
Write-Host "Showing decoded 0xB0 / 0xD4 / 0xE3 frames only. Ctrl+C to stop.`n"

if (-not (Test-Path $log)) {
  New-Item -ItemType File -Path $log -Force | Out-Null
}

Get-Content -Path $log -Wait -Tail 80 |
  Select-String -Pattern "CGM_RX|receiveCGMraw|0xb0|0xB0" |
  ForEach-Object { $_.Line } |
  python (Join-Path $PSScriptRoot "decode_sensor_frame.py") --watch
