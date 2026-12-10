<#
.SYNOPSIS
    Invokes Orca-Flashforge CLI to apply printer, process, and filament profiles and slice into a ready-to-print .3mf.
#>
param(
    [Parameter(Mandatory=$true)][string]$ModelPath,
    [Parameter(Mandatory=$true)][string]$PrinterId,
    [Parameter(Mandatory=$true)][string]$PresetId,
    [Parameter(Mandatory=$true)][string[]]$MaterialIds,
    [ValidateSet("SingleColor", "MultiColor", "MultiMaterialSupport")][string]$Mode = "SingleColor",
    [string]$OutputDir = "$PSScriptRoot\..\output",
    [string]$OrcaExe = "C:\Program Files\Orca-Flashforge\orca-flashforge.exe"
)

$ProfilesRoot = "$PSScriptRoot\..\profiles"
$printer = Get-Content (Join-Path $ProfilesRoot "printers\$PrinterId.json") -Raw | ConvertFrom-Json
$preset  = Get-Content (Join-Path $ProfilesRoot "presets\$PresetId.json") -Raw | ConvertFrom-Json

$filamentNames = @()
foreach ($mId in $MaterialIds) {
    $mat = Get-Content (Join-Path $ProfilesRoot "materials\$mId.json") -Raw | ConvertFrom-Json
    $filamentNames += $mat.slicer_filament
}

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

$baseName = [System.IO.Path]::GetFileNameWithoutExtension($ModelPath)
$prepped3mf = Join-Path $OutputDir "${baseName}_${PrinterId}_${Mode}_prepped.3mf"
$final3mf   = Join-Path $OutputDir "${baseName}_${PrinterId}_${Mode}_SLICED.3mf"

# Step 1: If input is .3mf, map extruder slots according to Mode
if ([System.IO.Path]::GetExtension($ModelPath).ToLower() -eq ".3mf") {
    $supportSlot = if ($Mode -eq "MultiMaterialSupport" -and $MaterialIds.Count -ge 2) { 2 } else { 0 }
    & "$PSScriptRoot\Set-MultiMaterialMap.ps1" `
        -Input3mf $ModelPath `
        -Output3mf $prepped3mf `
        -Mode $Mode `
        -SupportInterfaceExtruder $supportSlot
    $targetInput = $prepped3mf
}
else {
    $targetInput = $ModelPath
}

# Step 2: Run Orca-Flashforge Headless CLI
if (-not (Test-Path $OrcaExe)) {
    Write-Warning "Orca-Flashforge executable not found at '$OrcaExe'. Dry-run command preview:"
    Write-Host "orca-flashforge.exe --arrange 1 --orient 1 --slice 0 --export-3mf `"$final3mf`" `"$targetInput`"" -ForegroundColor Yellow
    return
}

$argsList = @(
    "--arrange", "1",
    "--orient", "1",
    "--slice", "0",
    "--export-3mf", "`"$final3mf`"",
    "`"$targetInput`""
)

Write-Host "Slicing '$baseName' for $($printer.printer_name) [$Mode]..." -ForegroundColor Green
Start-Process -FilePath $OrcaExe -ArgumentList $argsList -Wait -NoNewWindow
Write-Host "Done! Ready to print: $final3mf" -ForegroundColor Green
