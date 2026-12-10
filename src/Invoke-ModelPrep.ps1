<#
.SYNOPSIS
    Validates hardware compatibility and calculates exact uniform scale to fit a target printer.
#>
param(
    [Parameter(Mandatory=$true)][string]$PrinterId,
    [Parameter(Mandatory=$true)][double]$RawX,
    [Parameter(Mandatory=$true)][double]$RawY,
    [Parameter(Mandatory=$true)][double]$RawZ,
    [string[]]$MaterialIds = @("generic-pla"),
    [string]$ProfilesRoot = "$PSScriptRoot\..\profiles"
)

$printerPath = Join-Path $ProfilesRoot "printers\$PrinterId.json"
if (-not (Test-Path $printerPath)) {
    throw "Printer profile not found: $printerPath"
}
$printer = Get-Content $printerPath -Raw | ConvertFrom-Json

# Validate Toolhead Count
if ($MaterialIds.Count -gt $printer.toolheads) {
    throw "Printer '$($printer.printer_name)' supports max $($printer.toolheads) toolhead(s), but $($MaterialIds.Count) materials were assigned."
}

# Validate Abrasive Nozzle Compatibility per Slot
for ($i = 0; $i -lt $MaterialIds.Count; $i++) {
    $matId = $MaterialIds[$i]
    $matPath = Join-Path $ProfilesRoot "materials\$matId.json"
    if (-not (Test-Path $matPath)) {
        throw "Material profile not found: $matPath"
    }
    $mat = Get-Content $matPath -Raw | ConvertFrom-Json
    $nozzle = $printer.nozzles[$i]

    if ($mat.requires_abrasive_nozzle -and -not $nozzle.abrasive_ready) {
        Write-Warning "Slot $($nozzle.slot) on $($printer.printer_name) has a $($nozzle.material) nozzle. '$($mat.name)' requires a Hardened Steel nozzle!"
    }
}

# Calculate Safe Uniform Scale Percentage (with 2mm X/Y margin and 0.5mm Z ceiling buffer)
$scaleX = (($printer.build_volume_mm.x - 2.0) / $RawX) * 100.0
$scaleY = (($printer.build_volume_mm.y - 2.0) / $RawY) * 100.0
$scaleZ = (($printer.build_volume_mm.z - 0.5) / $RawZ) * 100.0

$uniformScale = [math]::Floor(([math]::Min($scaleX, [math]::Min($scaleY, $scaleZ))) * 100) / 100

$finalX = [math]::Round($RawX * ($uniformScale / 100.0), 2)
$finalY = [math]::Round($RawY * ($uniformScale / 100.0), 2)
$finalZ = [math]::Round($RawZ * ($uniformScale / 100.0), 2)

[PSCustomObject]@{
    Printer        = $printer.printer_name
    SlicerProfile  = $printer.slicer_profile
    SwapSystem     = $printer.swap_system
    UniformScalePct = $uniformScale
    FinalSizeMm    = "$finalX x $finalY x $finalZ"
    Materials      = ($MaterialIds -join ", ")
}
