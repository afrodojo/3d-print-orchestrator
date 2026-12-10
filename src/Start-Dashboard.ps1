<#
.SYNOPSIS
    Universal Digital Fabrication Dashboard (http://localhost:9090):
    Upload a picture or 3D file, select process/colors/materials, auto-select the best machine,
    and generate ready-to-run .3MF, .SVG, or .DXF files.
#>
param(
    [int]$Port = 9090
)

$RootDir = Split-Path -Parent $PSScriptRoot
$WebIndex = Join-Path $RootDir "web\index.html"
$ProfilesDir = Join-Path $RootDir "profiles"
$ModelsDir = Join-Path $RootDir "models"
$OutputDir = Join-Path $RootDir "output"
$ModelsFile = Join-Path $ModelsDir "library.json"

if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir | Out-Null }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()

Write-Host "======================================================" -ForegroundColor Cyan
Write-Host " Universal Fabrication Orchestrator running at:" -ForegroundColor Green
Write-Host " http://localhost:$Port/" -ForegroundColor Yellow
Write-Host " Press Ctrl+C in this window to stop the server." -ForegroundColor Gray
Write-Host "======================================================" -ForegroundColor Cyan

Start-Process "http://localhost:$Port/"

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $request = $context.Request
        $response = $context.Response
        $path = $request.Url.AbsolutePath

        try {
            if ($path -eq "/" -and $request.HttpMethod -eq "GET") {
                $html = Get-Content $WebIndex -Raw -Encoding UTF8
                $buffer = [System.Text.Encoding]::UTF8.GetBytes($html)
                $response.ContentType = "text/html; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            elseif ($path -eq "/api/config" -and $request.HttpMethod -eq "GET") {
                $printers = Get-ChildItem "$ProfilesDir\printers\*.json" | ForEach-Object {
                    $p = Get-Content $_.FullName -Raw | ConvertFrom-Json
                    if (-not $p.vendor) {
                        $p | Add-Member -NotePropertyName "vendor" -NotePropertyValue (($p.printer_name -split ' ')[0]) -Force
                    }
                    if (-not $p.category) {
                        $p | Add-Member -NotePropertyName "category" -NotePropertyValue "3DPrint" -Force
                    }
                    $p
                }
                $materials = Get-ChildItem "$ProfilesDir\materials\*.json" | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json }
                $presets = Get-ChildItem "$ProfilesDir\presets\*.json" | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json }
                $library = Get-Content $ModelsFile -Raw | ConvertFrom-Json

                $payload = @{
                    printers  = @($printers)
                    materials = @($materials)
                    presets   = @($presets)
                    models    = @($library.models)
                } | ConvertTo-Json -Depth 10

                $buffer = [System.Text.Encoding]::UTF8.GetBytes($payload)
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            elseif ($path -eq "/api/wizard" -and $request.HttpMethod -eq "POST") {
                $reader = New-Object System.IO.StreamReader($request.InputStream)
                $body = $reader.ReadToEnd() | ConvertFrom-Json

                $jobType       = $body.jobType
                $materialCat   = $body.materialCategory
                $multiColor    = [bool]$body.multiColor
                $multiMaterial = [bool]$body.multiMaterial
                $targetWidth   = [double]$body.targetWidthMm
                $slotColors    = @($body.slotColors)

                # 1. Save uploaded picture or 3D file
                $safeFileName = [System.IO.Path]::GetFileName($body.fileName)
                $destPath = Join-Path $ModelsDir $safeFileName
                $fileBytes = [System.Convert]::FromBase64String($body.base64Data)
                [System.IO.File]::WriteAllBytes($destPath, $fileBytes)

                $ext = [System.IO.Path]::GetExtension($safeFileName).ToLower()
                $isImage = $ext -in @(".png", ".jpg", ".jpeg", ".webp", ".bmp")

                # 2. Convert Picture if needed
                $convInfo = $null
                $workingModelPath = $destPath
                if ($isImage) {
                    $convInfo = & "$PSScriptRoot\Convert-ImageToFab.ps1" `
                        -ImagePath $destPath `
                        -JobType $jobType `
                        -TargetWidthMm $targetWidth
                    $workingModelPath = $convInfo.OutputFile
                }

                # 3. Auto-Select Best Machine in the Shop
                $rankedMachines = & "$PSScriptRoot\Select-BestMachine.ps1" `
                    -JobType $jobType `
                    -MaterialCategory $materialCat `
                    -MultiColor $multiColor `
                    -MultiMaterial $multiMaterial `
                    -TargetX $targetWidth `
                    -TargetY $targetWidth `
                    -TargetZ $targetWidth

                $bestMachine = @($rankedMachines)[0]

                # 4. If 3DPrint, run dimension scan + build self-contained READY.3mf
                $finalOutput = $workingModelPath
                $scaleSummary = "100% (Native 2D/CAD scale)"

                if ($jobType -eq "3DPrint" -and (Test-Path $workingModelPath)) {
                    $wExt = [System.IO.Path]::GetExtension($workingModelPath).ToLower()
                    if ($wExt -in @(".stl", ".3mf")) {
                        $dims = & "$PSScriptRoot\Get-ModelDimensions.ps1" -ModelPath $workingModelPath
                        $matList = if ($materialCat -match "cf") { @("flashforge-pla-cf") } else { @("generic-pla") }
                        if ($multiColor -and $bestMachine.Toolheads -gt 1) {
                            $matList = @("flashforge-pla-cf", "generic-pla", "translucent-petg", "generic-pla")[0..([math]::Min(3, $bestMachine.Toolheads - 1))]
                        }
                        elseif ($multiMaterial -and $bestMachine.Toolheads -gt 1) {
                            $matList = @("flashforge-pla-cf", "generic-pva")
                        }

                        $prep = & "$PSScriptRoot\Invoke-ModelPrep.ps1" `
                            -PrinterId $bestMachine.PrinterId `
                            -RawX $dims.X_mm -RawY $dims.Y_mm -RawZ $dims.Z_mm `
                            -MaterialIds $matList

                        $scaleSummary = "$($prep.UniformScalePct)% ($($prep.FinalSizeMm) mm)"
                        $modeStr = if ($multiMaterial) { "MultiMaterialSupport" } elseif ($multiColor) { "MultiColor" } else { "SingleColor" }
                        $baseName = [System.IO.Path]::GetFileNameWithoutExtension($safeFileName)
                        $ready3mf = Join-Path $OutputDir "${baseName}_$($bestMachine.PrinterId)_${modeStr}_READY.3mf"

                        & "$PSScriptRoot\Set-MultiMaterialMap.ps1" `
                            -InputModel $workingModelPath `
                            -Output3mf $ready3mf `
                            -PrinterId $bestMachine.PrinterId `
                            -PresetId "statue-high-detail" `
                            -MaterialIds $matList `
                            -SlotColors $slotColors `
                            -Mode $modeStr `
                            -ScalePct $prep.UniformScalePct

                        $finalOutput = $ready3mf
                    }
                }

                $respObj = [PSCustomObject]@{
                    BestMachine   = $bestMachine
                    AllCandidates = @($rankedMachines)
                    ScaleSummary  = $scaleSummary
                    OutputFile    = [System.IO.Path]::GetFileName($finalOutput)
                    OutputPath    = $finalOutput
                    ExtraNotes    = $(if ($convInfo) { $convInfo.Notes } else { "Direct mesh processed and configured." })
                } | ConvertTo-Json -Depth 8

                $buffer = [System.Text.Encoding]::UTF8.GetBytes($respObj)
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            elseif ($path -eq "/api/printer" -and $request.HttpMethod -eq "POST") {
                $reader = New-Object System.IO.StreamReader($request.InputStream)
                $body = $reader.ReadToEnd() | ConvertFrom-Json
                $newPrinter = & "$PSScriptRoot\Add-PrinterProfile.ps1" `
                    -Vendor $body.vendor -ModelName $body.modelName `
                    -BedX ([double]$body.bedX) -BedY ([double]$body.bedY) -BedZ ([double]$body.bedZ) `
                    -Toolheads ([int]$body.toolheads) -SwapSystem $body.swapSystem `
                    -NozzleDiameter ([double]$body.nozzleDiameter) -Slot1NozzleMaterial $body.slot1NozzleMaterial `
                    -SlicerEngine $body.slicerEngine
                $resultJson = $newPrinter | ConvertTo-Json -Depth 10
                $buffer = [System.Text.Encoding]::UTF8.GetBytes($resultJson)
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            else {
                $response.StatusCode = 404
            }
        }
        catch {
            $errJson = @{ error = $_.Exception.Message } | ConvertTo-Json
            $buffer = [System.Text.Encoding]::UTF8.GetBytes($errJson)
            $response.StatusCode = 500
            $response.ContentType = "application/json; charset=utf-8"
            $response.ContentLength64 = $buffer.Length
            $response.OutputStream.Write($buffer, 0, $buffer.Length)
        }
        $response.Close()
    }
}
finally {
    $listener.Stop()
}