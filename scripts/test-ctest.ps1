# Builds and runs the CMake/CTest unit test suites (no third_party downloads needed).
param(
  [ValidateSet('all', 'radio-common', 'mtradio', 'mtkradio', 'mtk-common')]
  [string]$Suite = 'all'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\toolchain.ps1"

$repo = Split-Path $PSScriptRoot -Parent
$tools = Initialize-Toolchain

$suites = @(
  @{ Name = 'radio-common'; Source = 'radio_common';        Build = 'build\radio_common'; Lang = 'CXX' }
  @{ Name = 'mtradio';      Source = 'mtradio';             Build = 'build\mtradio';      Lang = 'CXX' }
  @{ Name = 'mtkradio';     Source = 'mtkradio';            Build = 'build\mtkradio';     Lang = 'CXX' }
  @{ Name = 'mtk-common';   Source = 'driver\common\tests'; Build = 'build\mtk-common';   Lang = 'C'   }
)

foreach ($s in $suites) {
  if ($Suite -ne 'all' -and $Suite -ne $s.Name) { continue }
  "== $($s.Name)"
  Invoke-CMakeCTest -SourceDir (Join-Path $repo $s.Source) -BuildDir (Join-Path $repo $s.Build) -Lang $s.Lang -Tools $tools
}
