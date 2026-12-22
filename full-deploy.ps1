<#
.SYNOPSIS
  Full deploy of GrandNavigator: push committed work to main, deploy into the game,
  build a zip in the folder above, and delete this addon's older zips there.

.EXAMPLE
  .\full-deploy.ps1            # everything
  .\full-deploy.ps1 -DryRun    # report only; nothing is pushed, copied or deleted
  .\full-deploy.ps1 -Clean     # delete the game folders first, then copy everything
#>
param(
    [switch]$DryRun,
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$name = 'GrandNavigator'
$root = Split-Path $PSScriptRoot -Parent          # the folder holding deploy.ps1
$deploy = Join-Path $root 'deploy.ps1'
if (-not (Test-Path -LiteralPath $deploy)) { throw "deploy.ps1 not found in $root" }
$problem = $null                                  # why the push did not happen

# 1. Push, only from main and only when everything is committed.
$branch = git -C $PSScriptRoot rev-parse --abbrev-ref HEAD
if ($LASTEXITCODE) { throw 'git failed. Is this folder a git repository?' }
$dirty = git -C $PSScriptRoot status --porcelain
if ($branch -ne 'main') { $problem = "on branch '$branch', not main" }
elseif ($dirty) { $problem = 'there are uncommitted changes' }
elseif ($DryRun) { Write-Host 'would push main' }
else {
    git -C $PSScriptRoot push origin main
    if ($LASTEXITCODE) { $problem = 'git push failed, see the message above' }
}
if ($problem) { Write-Warning "Not pushed: $problem. Deploying the files as they are now." }

# 2. Deploy and zip. deploy.ps1 stops with an error before anything below if it cannot.
$started = Get-Date
& $deploy $name -DryRun:$DryRun -Clean:$Clean

# 3. Keep only the newest zip of this addon. Runs after the new one exists.
$zips = @(Get-ChildItem -LiteralPath $root -File |
    Where-Object { $_.Name -match "^$name-.+-\d{8}-\d{6}\.zip$" } |
    Sort-Object LastWriteTime -Descending)
if (-not $DryRun -and ($zips.Count -eq 0 -or $zips[0].LastWriteTime -lt $started.AddSeconds(-5))) {
    throw 'No new zip was written, so no old zip was deleted.'
}
$old = if ($DryRun) { $zips } else { $zips | Select-Object -Skip 1 }
foreach ($z in $old) {
    if ($DryRun) { Write-Host "would delete $($z.Name)" }
    else { Remove-Item -LiteralPath $z.FullName; Write-Host "deleted $($z.Name)" }
}

if ($problem) { Write-Warning "Finished, but NOT pushed: $problem." }
else { Write-Host 'Full deploy finished.' -ForegroundColor Green }
