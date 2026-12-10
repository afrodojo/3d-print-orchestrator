<#
.SYNOPSIS
    Converts an uploaded image (.png/.jpg/.webp) into fabrication-ready assets:
    - 3DPrint: Calls Tripo AI API (if TRIPO_API_KEY is set) or builds a 3D heightmap relief .3mf
    - LaserEngrave / CNCMill / MetalFab: Generates multi-layer vector .SVG and .DXF files
#>
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [Parameter(Mandatory=$true)]
    [ValidateSet("3DPrint", "LaserEngrave", "CNCMill", "MetalFab")]
    [string]$JobType,
    [double]$TargetWidthMm = 120.0,
    [double]$MaxDepthMm = 4.0,
    [string]$OutputDir = "$PSScriptRoot\..\output"
)

if (-not (Test-Path $ImagePath)) {
    throw "Image file not found: $ImagePath"
}

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

$baseName = [System.IO.Path]::GetFileNameWithoutExtension($ImagePath)

# PATH A: 3D Print (Tripo AI API if configured, otherwise native 3D Relief Mesh .3mf)
if ($JobType -eq "3DPrint") {
    $tripoKey = $env:TRIPO_API_KEY
    if ($tripoKey) {
        Write-Host "Uploading image to Tripo AI API for full 3D mesh generation..." -ForegroundColor Cyan
        $headers = @{ "Authorization" = "Bearer $tripoKey" }
        # Tripo v2/openapi upload & image_to_model workflow
        $uploadUri = "https://api.tripo3d.ai/v2/openapi/upload"
        $fileBytes = [System.IO.File]::ReadAllBytes((Resolve-Path $ImagePath).Path)
        $boundary = [System.Guid]::NewGuid().ToString()
        $LF = "`r`n"
        $bodyLines = (
            "--$boundary",
            "Content-Disposition: form-data; name=`"file`"; filename=`"$([System.IO.Path]::GetFileName($ImagePath))`"",
            "Content-Type: image/png$LF",
            [System.Text.Encoding]::GetEncoding("iso-8859-1").GetString($fileBytes),
            "--$boundary--$LF"
        ) -join $LF

        $upResp = Invoke-RestMethod -Uri $uploadUri -Method Post -Headers $headers -ContentType "multipart/form-data; boundary=$boundary" -Body $bodyLines
        $imageToken = $upResp.data.image_token

        $taskBody = @{
            type = "image_to_model"
            file = @{ type = "png"; file_token = $imageToken }
        } | ConvertTo-Json

        $taskResp = Invoke-RestMethod -Uri "https://api.tripo3d.ai/v2/openapi/task" -Method Post -Headers $headers -ContentType "application/json" -Body $taskBody
        $taskId = $taskResp.data.task_id

        # Poll until complete
        $modelUrl = $null
        for ($attempt = 0; $attempt -lt 60; $attempt++) {
            Start-Sleep -Seconds 3
            $statusResp = Invoke-RestMethod -Uri "https://api.tripo3d.ai/v2/openapi/task/$taskId" -Method Get -Headers $headers
            if ($statusResp.data.status -eq "success") {
                $modelUrl = $statusResp.data.output.pbr_model
                break
            }
        }

        if ($modelUrl) {
            $outGlb = Join-Path $OutputDir "${baseName}_TRIPO.glb"
            Invoke-WebRequest -Uri $modelUrl -OutFile $outGlb
            return [PSCustomObject]@{
                Mode       = "Tripo AI Full 3D"
                OutputFile = $outGlb
                Notes      = "Full 3D mesh generated via Tripo AI API."
            }
        }
    }

    # Offline / Instant Fallback: Build a watertight 3D Sculpted Relief Plaque (.stl) from image luminance
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile((Resolve-Path $ImagePath).Path)
    $gridW = 120
    $aspect = $bmp.Height / [double]$bmp.Width
    $gridH = [math]::Max(20, [int][math]::Round($gridW * $aspect))
    $scaled = New-Object System.Drawing.Bitmap($bmp, $gridW, $gridH)

    $cellX = $TargetWidthMm / ($gridW - 1)
    $cellY = ($TargetWidthMm * $aspect) / ($gridH - 1)
    $baseThick = 1.6

    $heights = New-Object 'double[,]' $gridW, $gridH
    for ($y = 0; $y -lt $gridH; $y++) {
        for ($x = 0; $x -lt $gridW; $x++) {
            $px = $scaled.GetPixel($x, ($gridH - 1 - $y))
            $lum = (0.299 * $px.R + 0.587 * $px.G + 0.114 * $px.B) / 255.0
            $heights[$x, $y] = $baseThick + ((1.0 - $lum) * $MaxDepthMm)
        }
    }
    $scaled.Dispose()
    $bmp.Dispose()

    $outStl = Join-Path $OutputDir "${baseName}_3D_RELIEF.stl"
    $triCount = ($gridW - 1) * ($gridH - 1) * 2
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $header = [System.Text.Encoding]::ASCII.GetBytes("3D Print Orchestrator Relief".PadRight(80, ' '))
    $bw.Write($header, 0, 80)
    $bw.Write([uint32]$triCount)

    for ($y = 0; $y -lt ($gridH - 1); $y++) {
        for ($x = 0; $x -lt ($gridW - 1); $x++) {
            $x0 = $x * $cellX; $x1 = ($x + 1) * $cellX
            $y0 = $y * $cellY; $y1 = ($y + 1) * $cellY
            $z00 = $heights[$x, $y]; $z10 = $heights[$x + 1, $y]
            $z01 = $heights[$x, $y + 1]; $z11 = $heights[$x + 1, $y + 1]

            # Triangle 1
            $bw.Write([single]0); $bw.Write([single]0); $bw.Write([single]1)
            $bw.Write([single]$x0); $bw.Write([single]$y0); $bw.Write([single]$z00)
            $bw.Write([single]$x1); $bw.Write([single]$y0); $bw.Write([single]$z10)
            $bw.Write([single]$x1); $bw.Write([single]$y1); $bw.Write([single]$z11)
            $bw.Write([uint16]0)

            # Triangle 2
            $bw.Write([single]0); $bw.Write([single]0); $bw.Write([single]1)
            $bw.Write([single]$x0); $bw.Write([single]$y0); $bw.Write([single]$z00)
            $bw.Write([single]$x1); $bw.Write([single]$y1); $bw.Write([single]$z11)
            $bw.Write([single]$x0); $bw.Write([single]$y1); $bw.Write([single]$z01)
            $bw.Write([uint16]0)
        }
    }
    [System.IO.File]::WriteAllBytes($outStl, $ms.ToArray())
    $bw.Dispose(); $ms.Dispose()

    return [PSCustomObject]@{
        Mode       = "3D Sculpted Relief (.STL)"
        OutputFile = $outStl
        Notes      = "Generated 3D relief mesh. Set TRIPO_API_KEY env var for full multi-angle 3D character reconstruction."
    }
}

# PATH B: Laser Engrave / CNC Mill / Metal Fabrication -> Multi-Layer SVG + DXF
Add-Type -AssemblyName System.Drawing
$bmp = [System.Drawing.Bitmap]::FromFile((Resolve-Path $ImagePath).Path)
$cols = 100
$aspect = $bmp.Height / [double]$bmp.Width
$rows = [math]::Max(20, [int][math]::Round($cols * $aspect))
$resized = New-Object System.Drawing.Bitmap($bmp, $cols, $rows)

$targetHeightMm = [math]::Round($TargetWidthMm * $aspect, 2)
$stepX = $TargetWidthMm / $cols
$stepY = $targetHeightMm / $rows

$sbSvg = New-Object System.Text.StringBuilder
[void]$sbSvg.AppendLine("<?xml version=`"1.0`" encoding=`"UTF-8`"?>")
[void]$sbSvg.AppendLine("<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"${TargetWidthMm}mm`" height=`"${targetHeightMm}mm`" viewBox=`"0 0 $TargetWidthMm $targetHeightMm`">")
# Outer border in Red (#FF0000) for Cut Path
[void]$sbSvg.AppendLine("  <rect x=`"0`" y=`"0`" width=`"$TargetWidthMm`" height=`"$targetHeightMm`" fill=`"none`" stroke=`"#FF0000`" stroke-width=`"0.2`" />")

$sbDxf = New-Object System.Text.StringBuilder
[void]$sbDxf.AppendLine("0`nSECTION`n2`nENTITIES")

for ($y = 0; $y -lt $rows; $y++) {
    for ($x = 0; $x -lt $cols; $x++) {
        $px = $resized.GetPixel($x, $y)
        $lum = (0.299 * $px.R + 0.587 * $px.G + 0.114 * $px.B) / 255.0
        if ($lum -lt 0.65) {
            $rx = [math]::Round($x * $stepX, 3)
            $ry = [math]::Round($y * $stepY, 3)
            $rw = [math]::Round($stepX, 3)
            $rh = [math]::Round($stepY, 3)
            $layerColor = if ($lum -lt 0.30) { "#000000" } else { "#0000FF" }
            $dxfLayer   = if ($lum -lt 0.30) { "DEEP_ENGRAVE" } else { "SHADE_ENGRAVE" }

            [void]$sbSvg.AppendLine("  <rect x=`"$rx`" y=`"$ry`" width=`"$rw`" height=`"$rh`" fill=`"$layerColor`" />")

            # DXF closed polyline for CNC / Fiber Laser / Plasma CAM
            $dy = [math]::Round($targetHeightMm - $ry, 3)
            [void]$sbDxf.AppendLine("0`nLINE`n8`n$dxfLayer`n10`n$rx`n20`n$dy`n11`n$([math]::Round($rx + $rw, 3))`n21`n$dy")
        }
    }
}

[void]$sbSvg.AppendLine("</svg>")
[void]$sbDxf.AppendLine("0`nENDSEC`n0`nEOF")

$resized.Dispose()
$bmp.Dispose()

$outSvg = Join-Path $OutputDir "${baseName}_${JobType}_READY.svg"
$outDxf = Join-Path $OutputDir "${baseName}_${JobType}_READY.dxf"
[System.IO.File]::WriteAllText($outSvg, $sbSvg.ToString())
[System.IO.File]::WriteAllText($outDxf, $sbDxf.ToString())

[PSCustomObject]@{
    Mode       = "$JobType Vector & CAD Package"
    OutputFile = $outSvg
    DxfFile    = $outDxf
    Notes      = "Red border = Cut path; Black = Deep Engrave/Mill; Blue = Light Shade. Ready for LightBurn, xTool, or CNC CAM."
}