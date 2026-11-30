# Builds the MediaTek MT7922/MT7921 user-mode radio daemon (nekodrop-radio-mtk.exe,
# mtkradio\) into build\mtkradio, and copies linux-firmware's MT7922/MT7921 blobs
# to build\mtkradio\firmware.
# Links statically against the MSVC runtime (/MT); no other dependencies.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\toolchain.ps1"

$repo = Split-Path $PSScriptRoot -Parent
$tools = Initialize-Toolchain
$src = Join-Path $repo 'mtkradio'
$fwSource = Join-Path $repo 'third_party\linux-firmware-mt7922'
foreach ($f in 'WIFI_MT7922_patch_mcu_1_1_hdr.bin', 'WIFI_RAM_CODE_MT7922_1.bin',
               'WIFI_MT7961_patch_mcu_1_2_hdr.bin', 'WIFI_RAM_CODE_MT7961_1.bin',
               'LICENCE.mediatek') {
  if (-not (Test-Path (Join-Path $fwSource $f))) { throw "$f missing in $fwSource`: run scripts\fetch-deps.ps1 first." }
}

$build = Join-Path $repo 'build\mtkradio'
Invoke-CMakeCTest -SourceDir $src -BuildDir $build -Tools $tools

$fwDest = Join-Path $build 'firmware'
New-Item -ItemType Directory -Force $fwDest | Out-Null
Copy-Item "$fwSource\*" $fwDest -Force

$exe = Join-Path $build 'nekodrop-radio-mtk.exe'
if (-not (Test-Path $exe)) { throw "expected binary missing: $exe" }
Get-ChildItem $build -Filter *.exe | Select-Object Name, Length
