# Builds the MediaTek MT7902 user-mode radio daemon (nekodrop-radio-mt.exe,
# mtradio\, ported from Linux mt76) and its probe (mtprobe.exe) into
# build\mtradio, and copies linux-firmware's MT7902 blobs to build\mtradio\firmware.
# Links statically against the MSVC runtime (/MT); no other dependencies.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\toolchain.ps1"

$repo = Split-Path $PSScriptRoot -Parent
$tools = Initialize-Toolchain
$src = Join-Path $repo 'mtradio'
$fwSource = Join-Path $repo 'third_party\linux-firmware-mt7902'
$mt7925Source = Join-Path $repo 'third_party\linux-firmware-mt7925'
$hasMt7902 = (Test-Path (Join-Path $fwSource 'WIFI_RAM_CODE_MT7902_1.bin')) -and
             (Test-Path (Join-Path $fwSource 'WIFI_MT7902_patch_mcu_1_1_hdr.bin'))
$hasMt7925 = (Test-Path (Join-Path $mt7925Source 'WIFI_RAM_CODE_MT7925_1_1.bin')) -and
             (Test-Path (Join-Path $mt7925Source 'WIFI_MT7925_PATCH_MCU_1_1_hdr.bin'))
if (-not $hasMt7902 -and -not $hasMt7925) {
  throw "MediaTek firmware missing in $fwSource / $mt7925Source`: run scripts\fetch-deps.ps1 first."
}

$build = Join-Path $repo 'build\mtradio'
Invoke-CMakeCTest -SourceDir $src -BuildDir $build -Tools $tools

# The MediaTek Windows driver's copy of this firmware answers no unified (UNI)
# commands, so the daemon needs linux-firmware's.
$fwDest = Join-Path $build 'firmware'
New-Item -ItemType Directory -Force $fwDest | Out-Null
if ($hasMt7902) { Copy-Item "$fwSource\*" $fwDest -Force }
if ($hasMt7925) {
  foreach ($f in 'WIFI_RAM_CODE_MT7925_1_1.bin', 'WIFI_MT7925_PATCH_MCU_1_1_hdr.bin') {
    Copy-Item (Join-Path $mt7925Source $f) $fwDest -Force
  }
}

$exe = Join-Path $build 'nekodrop-radio-mt.exe'
if (-not (Test-Path $exe)) { throw "expected binary missing: $exe" }
Get-ChildItem $build -Filter *.exe | Select-Object Name, Length
