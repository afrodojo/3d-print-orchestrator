<#
.SYNOPSIS
    Builds a self-contained, slicer-ready .3mf file with pre-applied uniform scaling,
    filament colors, material temperatures, process presets, and automatic Z-band or part color swaps
    for Orca-Flashforge, OrcaSlicer, Bambu Studio, and PrusaSlicer.
#>
param(
    [Parameter(Mandatory=$true)][string]$InputModel,
    [Parameter(Mandatory=$true)][string]$Output3mf,
    [Parameter(Mandatory=$true)][string]$PrinterId,
    [Parameter(Mandatory=$true)][string]$PresetId,
    [Parameter(Mandatory=$true)][string[]]$MaterialIds,
    [string[]]$SlotColors = @(),
    [ValidateSet("SingleColor", "MultiColor", "MultiMaterialSupport")][string]$Mode = "SingleColor",
    [double]$ScalePct = 100.0,
    [double]$FinalZMm = 0,
    [string]$ProfilesRoot = "$PSScriptRoot\..\profiles"
)

if (-not (Test-Path $InputModel)) {
    throw "Input model not found: $InputModel"
}

$printer = Get-Content (Join-Path $ProfilesRoot "printers\$PrinterId.json") -Raw | ConvertFrom-Json
$preset  = Get-Content (Join-Path $ProfilesRoot "presets\$PresetId.json") -Raw | ConvertFrom-Json

$materials = @()
foreach ($mId in $MaterialIds) {
    $materials += Get-Content (Join-Path $ProfilesRoot "materials\$mId.json") -Raw | ConvertFrom-Json
}

$filamentColours = @()
$filamentTypes   = @()
$filamentVendor  = @()
$nozzleTemps     = @()
$nozzleTempsInit = @()
$bedTemps        = @()
$bedTempsInit    = @()

for ($i = 0; $i -lt $materials.Count; $i++) {
    $mat = $materials[$i]
    $hex = if ($i -lt $SlotColors.Count -and $SlotColors[$i]) { $SlotColors[$i] } else { $mat.default_color_hex }
    if (-not $hex.StartsWith("#")) { $hex = "#$hex" }

    $fType = "PLA"
    if ($mat.id -match "petg") { $fType = "PETG" }
    elseif ($mat.id -match "pva") { $fType = "PVA" }
    elseif ($mat.id -match "asa") { $fType = "ASA" }
    elseif ($mat.id -match "abs") { $fType = "ABS" }
    elseif ($mat.id -match "tpu") { $fType = "TPU" }

    $filamentColours += $hex.ToUpper()
    $filamentTypes   += $fType
    $filamentVendor  += $(if ($printer.vendor) { $printer.vendor } else { "Generic" })
    $nozzleTemps     += [string]$mat.nozzle_temp_c
    $nozzleTempsInit += [string]$mat.nozzle_temp_c
    $bedTemps        += [string]$mat.bed_temp_c
    $bedTempsInit    += [string]$mat.bed_temp_c
}

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("3mf_build_" + [guid]::NewGuid().ToString("N"))
$extractDir = Join-Path $tempDir "extracted"
New-Item -ItemType Directory -Path $extractDir | Out-Null

try {
    $ext = [System.IO.Path]::GetExtension($InputModel).ToLower()
    $scaleFactor = $ScalePct / 100.0

    if ($ext -eq ".3mf") {
        $zipCopy = Join-Path $tempDir "src.zip"
        Copy-Item -Path $InputModel -Destination $zipCopy
        Expand-Archive -Path $zipCopy -DestinationPath $extractDir -Force
        Remove-Item $zipCopy
    }
    elseif ($ext -eq ".stl") {
        New-Item -ItemType Directory -Path "$extractDir\_rels" | Out-Null
        New-Item -ItemType Directory -Path "$extractDir\3D" | Out-Null

        $contentTypes = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/><Default Extension="config" ContentType="text/plain"/></Types>'
        [System.IO.File]::WriteAllText("$extractDir\[Content_Types].xml", $contentTypes)

        $relsXml = '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>'
        [System.IO.File]::WriteAllText("$extractDir\_rels\.rels", $relsXml)

        $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path $InputModel).Path)
        $sbVerts = New-Object System.Text.StringBuilder
        $sbTris  = New-Object System.Text.StringBuilder
        $vIndex  = 0

        if ($bytes.Length -ge 84 -and (84 + ([BitConverter]::ToUInt32($bytes, 80) * 50)) -eq $bytes.Length) {
            $triCount = [BitConverter]::ToUInt32($bytes, 80)
            for ($t = 0; $t -lt $triCount; $t++) {
                $off = 84 + ($t * 50) + 12
                for ($v = 0; $v -lt 3; $v++) {
                    $vo = $off + ($v * 12)
                    $vx = [BitConverter]::ToSingle($bytes, $vo)
                    $vy = [BitConverter]::ToSingle($bytes, $vo + 4)
                    $vz = [BitConverter]::ToSingle($bytes, $vo + 8)
                    [void]$sbVerts.AppendLine("          <vertex x=`"$vx`" y=`"$vy`" z=`"$vz`" />")
                }
                $v1 = $vIndex; $v2 = $vIndex + 1; $v3 = $vIndex + 2
                [void]$sbTris.AppendLine("          <triangle v1=`"$v1`" v2=`"$v2`" v3=`"$v3`" />")
                $vIndex += 3
            }
        }
        else {
            foreach ($line in [System.IO.File]::ReadLines((Resolve-Path $InputModel).Path)) {
                $tr = $line.Trim()
                if ($tr.StartsWith("vertex ")) {
                    $p = $tr -split '\s+'
                    [void]$sbVerts.AppendLine("          <vertex x=`"$($p[1])`" y=`"$($p[2])`" z=`"$($p[3])`" />")
                    $vIndex++
                    if ($vIndex % 3 -eq 0) {
                        $v1 = $vIndex - 3; $v2 = $vIndex - 2; $v3 = $vIndex - 1
                        [void]$sbTris.AppendLine("          <triangle v1=`"$v1`" v2=`"$v2`" v3=`"$v3`" />")
                    }
                }
            }
        }

        $modelXml = '<?xml version="1.0" encoding="UTF-8"?>' + "`n" +
                    '<model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">' + "`n" +
                    '  <resources><object id="1" type="model"><mesh><vertices>' + "`n" +
                    $sbVerts.ToString() +
                    '  </vertices><triangles>' + "`n" +
                    $sbTris.ToString() +
                    '  </triangles></mesh></object></resources><build><item objectid="1" /></build></model>'
        [System.IO.File]::WriteAllText("$extractDir\3D\3dmodel.model", $modelXml)
    }

    # 1. Pre-scale geometry & center on bed
    $modelFiles = Get-ChildItem -Path $extractDir -Recurse -Filter "*.model"
    $maxZAfterScale = $FinalZMm

    foreach ($mf in $modelFiles) {
        [xml]$mXml = Get-Content $mf.FullName -Raw
        $verts = $mXml.SelectNodes("//*[local-name()='vertex']")
        if ($verts.Count -gt 0) {
            $rawMinX = [double]::PositiveInfinity; $rawMaxX = [double]::NegativeInfinity
            $rawMinY = [double]::PositiveInfinity; $rawMaxY = [double]::NegativeInfinity
            $rawMinZ = [double]::PositiveInfinity; $rawMaxZ = [double]::NegativeInfinity

            foreach ($v in $verts) {
                $x = [double]$v.GetAttribute("x")
                $y = [double]$v.GetAttribute("y")
                $z = [double]$v.GetAttribute("z")
                if ($x -lt $rawMinX) { $rawMinX = $x }; if ($x -gt $rawMaxX) { $rawMaxX = $x }
                if ($y -lt $rawMinY) { $rawMinY = $y }; if ($y -gt $rawMaxY) { $rawMaxY = $y }
                if ($z -lt $rawMinZ) { $rawMinZ = $z }; if ($z -gt $rawMaxZ) { $rawMaxZ = $z }
            }

            $centerX = ($rawMinX + $rawMaxX) / 2.0
            $centerY = ($rawMinY + $rawMaxY) / 2.0
            $bedCenterX = $printer.build_volume_mm.x / 2.0
            $bedCenterY = $printer.build_volume_mm.y / 2.0

            foreach ($v in $verts) {
                $nx = [math]::Round((([double]$v.GetAttribute("x") - $centerX) * $scaleFactor) + $bedCenterX, 4)
                $ny = [math]::Round((([double]$v.GetAttribute("y") - $centerY) * $scaleFactor) + $bedCenterY, 4)
                $nz = [math]::Round((([double]$v.GetAttribute("z") - $rawMinZ) * $scaleFactor), 4)
                $v.SetAttribute("x", [string]$nx)
                $v.SetAttribute("y", [string]$ny)
                $v.SetAttribute("z", [string]$nz)
            }

            $maxZAfterScale = [math]::Round(($rawMaxZ - $rawMinZ) * $scaleFactor, 2)
            $mXml.Save($mf.FullName)
        }
    }

    # 2. Write Metadata/model_settings.config
    $metaDir = Join-Path $extractDir "Metadata"
    if (-not (Test-Path $metaDir)) { New-Item -ItemType Directory -Path $metaDir | Out-Null }

    $modelSettingsPath = Join-Path $metaDir "model_settings.config"
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($InputModel)

    $layerRangesXml = ""
    if ($Mode -eq "MultiColor" -and $materials.Count -gt 1 -and $maxZAfterScale -gt 0) {
        $bandCount = $materials.Count
        $bandHeight = $maxZAfterScale / $bandCount
        $sbRanges = New-Object System.Text.StringBuilder
        for ($b = 0; $b -lt $bandCount; $b++) {
            $zStart = [math]::Round($b * $bandHeight, 2)
            $zEnd   = if ($b -eq ($bandCount - 1)) { [math]::Round($maxZAfterScale + 0.5, 2) } else { [math]::Round(($b + 1) * $bandHeight, 2) }
            $slotNum = $b + 1
            [void]$sbRanges.AppendLine("    <layer_range min_z=`"$zStart`" max_z=`"$zEnd`">")
            [void]$sbRanges.AppendLine("      <metadata key=`"extruder`" value=`"$slotNum`"/>")
            [void]$sbRanges.AppendLine("    </layer_range>")
        }
        $layerRangesXml = $sbRanges.ToString()
    }

    $modelSettingsXml = '<?xml version="1.0" encoding="UTF-8"?>' + "`n" +
                        '<config>' + "`n" +
                        '  <object id="1">' + "`n" +
                        "    <metadata key=`"name`" value=`"$baseName`"/>`n" +
                        '    <metadata key="extruder" value="1"/>' + "`n" +
                        '    <part id="1" subtype="normal_part">' + "`n" +
                        "      <metadata key=`"name`" value=`"$baseName`"/>`n" +
                        '      <metadata key="extruder" value="1"/>' + "`n" +
                        '    </part>' + "`n" +
                        $layerRangesXml +
                        '  </object>' + "`n" +
                        '  <plate>' + "`n" +
                        '    <metadata key="plater_id" value="1"/>' + "`n" +
                        '    <metadata key="plater_name" value="AutoConfigured_Plate"/>' + "`n" +
                        '    <model_instance>' + "`n" +
                        '      <metadata key="object_id" value="1"/>' + "`n" +
                        '      <metadata key="instance_id" value="0"/>' + "`n" +
                        '    </model_instance>' + "`n" +
                        '  </plate>' + "`n" +
                        '</config>'
    [System.IO.File]::WriteAllText($modelSettingsPath, $modelSettingsXml)

    # 3. Write Metadata/project_settings.config
    $projectSettingsPath = Join-Path $metaDir "project_settings.config"
    $supportInterfaceSlot = if ($Mode -eq "MultiMaterialSupport" -and $materials.Count -ge 2) { "2" } else { "0" }

    $projConfig = [ordered]@{
        printer_model                    = $printer.printer_name
        printer_settings_id              = $printer.slicer_profile
        printable_area                   = @(
            "0x0",
            "$($printer.build_volume_mm.x)x0",
            "$($printer.build_volume_mm.x)x$($printer.build_volume_mm.y)",
            "0x$($printer.build_volume_mm.y)"
        )
        printable_height                 = [string]$printer.build_volume_mm.z
        nozzle_diameter                  = @([string]$printer.nozzles[0].diameter)
        filament_colour                  = $filamentColours
        filament_type                    = $filamentTypes
        filament_vendor                  = $filamentVendor
        nozzle_temperature               = $nozzleTemps
        nozzle_temperature_initial_layer = $nozzleTempsInit
        bed_temperature                  = $bedTemps
        bed_temperature_initial_layer    = $bedTempsInit
        layer_height                     = [string]$preset.layer_height
        initial_layer_print_height       = "0.2"
        sparse_infill_density            = [string]$preset.sparse_infill_density
        sparse_infill_pattern            = [string]$preset.sparse_infill_pattern
        wall_loops                       = [string]$preset.wall_loops
        enable_support                   = if ($preset.enable_support) { "1" } else { "0" }
        support_type                     = [string]$preset.support_type
        support_on_build_plate_only      = if ($preset.support_on_build_plate_only) { "1" } else { "0" }
        support_threshold_angle          = [string]$preset.support_threshold_angle
        support_interface_filament       = $supportInterfaceSlot
    }

    $projConfig | ConvertTo-Json -Depth 10 | Set-Content -Path $projectSettingsPath -Encoding UTF8

    # 4. Package into final .3mf
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path $Output3mf) { Remove-Item $Output3mf -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($extractDir, $Output3mf)

    Write-Host "Built ready-to-slice .3mf: $Output3mf" -ForegroundColor Green
}
finally {
    if (Test-Path $tempDir) {
        Remove-Item -Path $tempDir -Recurse -Force
    }
}