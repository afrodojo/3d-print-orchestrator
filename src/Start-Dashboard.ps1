<#
.SYNOPSIS
    Starts the local Web GUI (http://localhost:9090) to add printers from any vendor,
    upload/scan 3D models, and generate self-contained, ready-to-slice .3mf files.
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

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()

Write-Host "======================================================" -ForegroundColor Cyan
Write-Host " 3D Print Orchestrator GUI running at:" -ForegroundColor Green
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
                        $vendorGuess = ($p.printer_name -split ' ')[0]
                        $p | Add-Member -NotePropertyName "vendor" -NotePropertyValue $vendorGuess -Force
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
            elseif ($path -eq "/api/printer" -and $request.HttpMethod -eq "POST") {
                $reader = New-Object System.IO.StreamReader($request.InputStream)
                $body = $reader.ReadToEnd() | ConvertFrom-Json

                $newPrinter = & "$PSScriptRoot\Add-PrinterProfile.ps1" `
                    -Vendor $body.vendor `
                    -ModelName $body.modelName `
                    -BedX ([double]$body.bedX) `
                    -BedY ([double]$body.bedY) `
                    -BedZ ([double]$body.bedZ) `
                    -Toolheads ([int]$body.toolheads) `
                    -SwapSystem $body.swapSystem `
                    -NozzleDiameter ([double]$body.nozzleDiameter) `
                    -Slot1NozzleMaterial $body.slot1NozzleMaterial `
                    -SlicerEngine $body.slicerEngine

                $resultJson = $newPrinter | ConvertTo-Json -Depth 10
                $buffer = [System.Text.Encoding]::UTF8.GetBytes($resultJson)
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            elseif ($path -eq "/api/upload" -and $request.HttpMethod -eq "POST") {
                $reader = New-Object System.IO.StreamReader($request.InputStream)
                $body = $reader.ReadToEnd() | ConvertFrom-Json

                $safeFileName = [System.IO.Path]::GetFileName($body.fileName)
                $destPath = Join-Path $ModelsDir $safeFileName
                $fileBytes = [System.Convert]::FromBase64String($body.base64Data)
                [System.IO.File]::WriteAllBytes($destPath, $fileBytes)

                $scanResult = & "$PSScriptRoot\Get-ModelDimensions.ps1" `
                    -ModelPath $destPath `
                    -DisplayName $body.displayName `
                    -DefaultPreset $body.defaultPreset `
                    -AddToLibrary

                $resultJson = $scanResult | ConvertTo-Json -Depth 5
                $buffer = [System.Text.Encoding]::UTF8.GetBytes($resultJson)
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $buffer.Length
                $response.OutputStream.Write($buffer, 0, $buffer.Length)
            }
            elseif ($path -eq "/api/build3mf" -and $request.HttpMethod -eq "POST") {
                $reader = New-Object System.IO.StreamReader($request.InputStream)
                $body = $reader.ReadToEnd() | ConvertFrom-Json

                $prepResult = & "$PSScriptRoot\Invoke-ModelPrep.ps1" `
                    -PrinterId $body.printerId `
                    -RawX ([double]$body.rawX) `
                    -RawY ([double]$body.rawY) `
                    -RawZ ([double]$body.rawZ) `
                    -MaterialIds $body.materials

                $modelFullPath = Join-Path $RootDir $body.modelFile
                $baseName = [System.IO.Path]::GetFileNameWithoutExtension($modelFullPath)
                $outFileName = "${baseName}_$($body.printerId)_$($body.mode)_READY.3mf"
                $outFullPath = Join-Path $OutputDir $outFileName

                if (Test-Path $modelFullPath) {
                    & "$PSScriptRoot\Set-MultiMaterialMap.ps1" `
                        -InputModel $modelFullPath `
                        -Output3mf $outFullPath `
                        -PrinterId $body.printerId `
                        -PresetId $body.presetId `
                        -MaterialIds $body.materials `
                        -SlotColors $body.slotColors `
                        -Mode $body.mode `
                        -ScalePct $prepResult.UniformScalePct
                }

                $respPayload = [PSCustomObject]@{
                    Prep         = $prepResult
                    OutputExists = (Test-Path $outFullPath)
                    OutputPath   = $outFullPath
                    OutputFile   = $outFileName
                } | ConvertTo-Json -Depth 6

                $buffer = [System.Text.Encoding]::UTF8.GetBytes($respPayload)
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