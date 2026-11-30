# Applies a standard git format-patch queue idempotently to a repository working
# tree (using git apply so unrelated dirty files stay intact) or to a staged copy.
param(
  [Parameter(Mandatory = $true)][string]$TargetDir,
  [Parameter(Mandatory = $true)][string]$PatchDir,
  [int]$Strip = 1
)
$ErrorActionPreference = 'Stop'

$target = (Resolve-Path $TargetDir).Path
$patchRoot = (Resolve-Path $PatchDir).Path
$patches = @(Get-ChildItem $patchRoot -Filter '*.patch' | Sort-Object Name)
if ($patches.Count -eq 0) {
  throw "No .patch files found in $patchRoot"
}

$queueName = Split-Path $patchRoot -Leaf
$parentDir = Split-Path $target -Parent
$hadCeiling = Test-Path Env:GIT_CEILING_DIRECTORIES
$oldCeiling = $env:GIT_CEILING_DIRECTORIES

try {
  # Keep git from climbing above $target when patching a staged directory
  # inside the superproject's build\ tree.
  $env:GIT_CEILING_DIRECTORIES = $parentDir
  $gitDirRaw = (& git -C $target rev-parse --git-dir 2>$null)
  $isGitRepo = ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($gitDirRaw))
  $global:LASTEXITCODE = 0

  if ($isGitRepo) {
    $gitDir = $gitDirRaw.Trim()
    if (-not [System.IO.Path]::IsPathRooted($gitDir)) {
      $gitDir = [System.IO.Path]::GetFullPath((Join-Path $target $gitDir))
    }

    $touchedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $hashParts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in $patches) {
      $hashParts.Add("$($p.Name)=$((Get-FileHash $p.FullName -Algorithm SHA256).Hash)")
      $numstat = & git apply "-p$Strip" --numstat $p.FullName
      if ($LASTEXITCODE -ne 0) {
        throw "Failed to inspect patch $($p.Name)"
      }
      foreach ($line in $numstat) {
        $cols = $line -split "`t", 3
        if ($cols.Count -eq 3 -and -not [string]::IsNullOrWhiteSpace($cols[2])) {
          [void]$touchedSet.Add($cols[2])
        }
      }
    }
    $touchedFiles = @($touchedSet)

    $headSha = (& git -C $target rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw "git rev-parse HEAD failed in $target" }
    $queueSig = "$headSha|" + ($hashParts -join ';')
    $stampPath = Join-Path $gitDir "nekodrop-patch-$queueName.stamp"

    if ((Test-Path $stampPath) -and ((Get-Content $stampPath -Raw).Trim() -eq $queueSig)) {
      if ($touchedFiles.Count -gt 0) {
        & git -C $target diff --quiet -- @touchedFiles
        $diffExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($diffExit -eq 1) {
          Write-Output "${queueName}: already applied ($($patches.Count) patches)"
          exit 0
        }
      } else {
        Write-Output "${queueName}: already applied ($($patches.Count) patches)"
        exit 0
      }
    }

    if ($touchedFiles.Count -gt 0) {
      & git -C $target checkout HEAD -- @touchedFiles
      if ($LASTEXITCODE -ne 0) {
        throw "git checkout HEAD failed while resetting patch targets in $target"
      }
    }

    foreach ($p in $patches) {
      & git -C $target apply "-p$Strip" $p.FullName
      if ($LASTEXITCODE -ne 0) {
        throw "git apply failed for $($p.Name) in $target"
      }
    }
    Set-Content -Path $stampPath -Value $queueSig -Encoding ascii -NoNewline
    Write-Output "${queueName}: applied $($patches.Count) patches"
    return
  }

  foreach ($p in $patches) {
    & git -C $target apply "-p$Strip" $p.FullName
    if ($LASTEXITCODE -ne 0) {
      throw "git apply failed for $($p.Name) in $target"
    }
  }
  Write-Output "${queueName}: applied $($patches.Count) patches"
} finally {
  if ($hadCeiling) {
    $env:GIT_CEILING_DIRECTORIES = $oldCeiling
  } else {
    Remove-Item Env:GIT_CEILING_DIRECTORIES -ErrorAction SilentlyContinue
  }
}
