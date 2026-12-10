<#
.SYNOPSIS
    Creates or updates a vendor-agnostic 3D printer profile in profiles\printers\.
#>
param(
    [Parameter(Mandatory=$true)][string]$Vendor,
    [Parameter(Mandatory=$true)][string]$ModelName,
    [Parameter(Mandatory=$true)][double]$BedX,
    [Parameter(Mandatory=$true)][double]$BedY,
    [Parameter(Mandatory=$true)][double]$BedZ,
    [int]$Toolheads = 1,
    [ValidateSet("Single", "AMS / MMU", "Toolchanger / FlashSwap", "IDEX")][string]$SwapSystem = "Single",
    [double]$NozzleDiameter = 0.4,
    [ValidateSet("Hardened Steel", "Stainless Steel", "Brass", "Ruby / Tungsten")][string]$Slot1NozzleMaterial = "Hardened Steel",
    [string]$SlicerEngine = "OrcaSlicer / Orca-Flashforge",
    [string]$SlicerProfile = "",
    [string]$ProfilesRoot = "$PSScriptRoot\..\profiles"
)

$fullName = "$Vendor $ModelName".Trim()
$slug = ($fullName.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')

if (-not $SlicerProfile) {
    $SlicerProfile = "$fullName $NozzleDiameter nozzle"
}

$nozzles = @()
for ($i = 1; $i -le $Toolheads; $i++) {
    $mat = if ($i -eq 1) { $Slot1NozzleMaterial } else { "Stainless Steel" }
    $isAbrasiveReady = ($mat -in @("Hardened Steel", "Ruby / Tungsten"))
    $nozzles += [PSCustomObject]@{
        slot           = $i
        diameter       = $NozzleDiameter
        material       = $mat
        abrasive_ready = $isAbrasiveReady
    }
}

$profileObj = [PSCustomObject]@{
    id              = $slug
    vendor          = $Vendor
    printer_name    = $fullName
    slicer_engine   = $SlicerEngine
    slicer_profile  = $SlicerProfile
    build_volume_mm = [PSCustomObject]@{ x = $BedX; y = $BedY; z = $BedZ }
    toolheads       = $Toolheads
    swap_system     = $SwapSystem
    nozzles         = $nozzles
}

$outPath = Join-Path $ProfilesRoot "printers\$slug.json"
$profileObj | ConvertTo-Json -Depth 10 | Set-Content -Path $outPath -Encoding UTF8

Write-Host "Saved printer profile: $outPath" -ForegroundColor Green
$profileObj
