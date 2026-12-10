<#
.SYNOPSIS
    Starts a lightweight local Web GUI (http://localhost:8080) using native .NET HttpListener
    to manage your 3D models, select printers/materials, and trigger slicing.
#>
param(
    [int]$Port = 8080
)

$RootDir = Split-Path -Parent $PSScriptRoot
$WebIndex = Join-Path $RootDir "web\index.html"
$ProfilesDir = Join-Path $RootDir "profiles"
$ModelsFile = Join-Path $RootDir "models\library.json"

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

        if ($path -eq "/" -and $request.HttpMethod -eq "GET") {
            $html = Get-Content $WebIndex -Raw -Encoding UTF8
            $buffer = [System.Text.Encoding]::UTF8.GetBytes($html)
            $response.ContentType = "text/html; charset=utf-8"
            $response.ContentLength64 = $buffer.Length
            $response.OutputStream.Write($buffer, 0, $buffer.Length)
        }
        elseif ($path -eq "/api/config" -and $request.HttpMethod -eq "GET") {
            $printers = Get-ChildItem "$ProfilesDir\printers\*.json" | ForEach-Object { Get-Content $_.FullName -Raw | ConvertFrom-Json }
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
        elseif ($path -eq "/api/prepare" -and $request.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($request.InputStream)
            $body = $reader.ReadToEnd() | ConvertFrom-Json

            $prepResult = & "$PSScriptRoot\Invoke-ModelPrep.ps1" `
                -PrinterId $body.printerId `
                -RawX $body.rawX `
                -RawY $body.rawY `
                -RawZ $body.rawZ `
                -MaterialIds $body.materials

            $resultJson = $prepResult | ConvertTo-Json -Depth 5
            $buffer = [System.Text.Encoding]::UTF8.GetBytes($resultJson)
            $response.ContentType = "application/json; charset=utf-8"
            $response.ContentLength64 = $buffer.Length
            $response.OutputStream.Write($buffer, 0, $buffer.Length)
        }
        else {
            $response.StatusCode = 404
        }
        $response.Close()
    }
}
finally {
    $listener.Stop()
}
