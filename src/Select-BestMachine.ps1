<#
.SYNOPSIS
    Automatically evaluates all registered machines across 3D Printing, Laser, CNC, and Metal Fabrication
    and selects the best device for the requested job, material, color mode, and size.
#>
param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("3DPrint", "LaserEngrave", "CNCMill", "MetalFab")]
    [string]$JobType,

    [string]$MaterialCategory = "pla",
    [bool]$MultiColor = $false,
    [bool]$MultiMaterial = $false,
    [double]$TargetX = 150,
    [double]$TargetY = 150,
    [double]$TargetZ = 150,
    [string]$ProfilesRoot = "$PSScriptRoot\..\profiles"
)

$printers = Get-ChildItem "$ProfilesRoot\printers\*.json" | ForEach-Object {
    Get-Content $_.FullName -Raw | ConvertFrom-Json
}

$scored = @()

foreach ($p in $printers) {
    $score = 0
    $reasons = @()

    # Infer category for legacy 3D printer JSONs that omit "category"
    $cat = if ($p.category) { $p.category } else { "3DPrint" }

    # 1. Category / Process Match (Primary Filter)
    if ($cat -eq $JobType) {
        $score += 100
        $reasons += "Matches $JobType workflow"
    }
    elseif (($JobType -eq "MetalFab" -and $cat -eq "CNC") -or ($JobType -eq "CNC" -and $cat -eq "MetalFab")) {
        $score += 40
        $reasons += "Capable secondary metal/milling machine"
    }
    else {
        continue
    }

    # 2. Material Support Check
    $matLower = $MaterialCategory.ToLower()
    if ($p.supported_materials) {
        if ($p.supported_materials -contains $matLower) {
            $score += 50
            $reasons += "Validated for '$MaterialCategory'"
        }
        else {
            $score -= 40
            $reasons += "Warning: '$MaterialCategory' not in primary list"
        }
    }
    elseif ($cat -eq "3DPrint") {
        if ($matLower -match "cf|gf|carbon|metal") {
            if ($p.nozzles[0].abrasive_ready) {
                $score += 50
                $reasons += "Hardened nozzle ready for abrasive composite"
            }
            else {
                $score -= 60
                $reasons += "Lacks hardened nozzle for $MaterialCategory"
            }
        }
        else {
            $score += 30
        }
    }

    # 3. Multi-Color / Multi-Material Hardware Check
    if ($MultiColor -or $MultiMaterial) {
        if ($p.toolheads -gt 1) {
            $score += 60
            $reasons += "Hardware multi-tool/channel ($($p.swap_system), $($p.toolheads) slots)"
        }
        else {
            $score -= 30
            $reasons += "Single-tool machine (requires manual swaps)"
        }
    }
    else {
        if ($p.toolheads -eq 1) {
            $score += 15
            $reasons += "Fast single-head setup"
        }
    }

    # 4. Work Envelope Fit Check
    $fitsDirect = ($TargetX -le $p.build_volume_mm.x) -and ($TargetY -le $p.build_volume_mm.y) -and ($TargetZ -le $p.build_volume_mm.z)
    if ($fitsDirect) {
        $score += 25
        $reasons += "Fits inside $($p.build_volume_mm.x)x$($p.build_volume_mm.y)x$($p.build_volume_mm.z)mm work area"
    }
    else {
        $reasons += "Will auto-scale down to fit $($p.build_volume_mm.x)x$($p.build_volume_mm.y)x$($p.build_volume_mm.z)mm"
    }

    $scored += [PSCustomObject]@{
        Score       = $score
        PrinterId   = $p.id
        PrinterName = $p.printer_name
        Vendor      = $(if ($p.vendor) { $p.vendor } else { "Generic" })
        Category    = $cat
        SwapSystem  = $p.swap_system
        Toolheads   = $p.toolheads
        Slicer      = $p.slicer_engine
        Reasons     = ($reasons -join " • ")
    }
}

$ranked = $scored | Sort-Object -Property Score -Descending
if ($ranked.Count -eq 0) {
    throw "No registered machines support job type '$JobType'. Add a machine in the dashboard first."
}

$ranked