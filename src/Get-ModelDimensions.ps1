<#
.SYNOPSIS
    Extracts exact X, Y, Z bounding-box dimensions (in mm) from .stl (Binary/ASCII) and .3mf files,
    and optionally adds the model directly into models\library.json.
#>
param(
    [Parameter(Mandatory=$true)][string]$ModelPath,
    [string]$DisplayName,
    [string]$DefaultPreset = "statue-high-detail",
    [switch]$AddToLibrary,
    [string]$LibraryPath = "$PSScriptRoot\..\models\library.json"
)

if (-not (Test-Path $ModelPath)) {
    throw "Model file not found: $ModelPath"
}

$resolvedPath = (Resolve-Path $ModelPath).Path
$ext = [System.IO.Path]::GetExtension($resolvedPath).ToLower()

$minX = [double]::PositiveInfinity; $maxX = [double]::NegativeInfinity
$minY = [double]::PositiveInfinity; $maxY = [double]::NegativeInfinity
$minZ = [double]::PositiveInfinity; $maxZ = [double]::NegativeInfinity

function Update-Bounds([double]$x, [double]$y, [double]$z) {
    if ($x -lt $script:minX) { $script:minX = $x }
    if ($x -gt $script:maxX) { $script:maxX = $x }
    if ($y -lt $script:minY) { $script:minY = $y }
    if ($y -gt $script:maxY) { $script:maxY = $y }
    if ($z -lt $script:minZ) { $script:minZ = $z }
    if ($z -gt $script:maxZ) { $script:maxZ = $z }
}

if ($ext -eq ".stl") {
    $bytes = [System.IO.File]::ReadAllBytes($resolvedPath)
    $isBinary = $false

    if ($bytes.Length -ge 84) {
        $triCount = [BitConverter]::ToUInt32($bytes, 80)
        $expectedLen = 84 + ($triCount * 50)
        if ($expectedLen -eq $bytes.Length) {
            $isBinary = $true
        }
    }

    if ($isBinary) {
        $triCount = [BitConverter]::ToUInt32($bytes, 80)
        for ($i = 0; $i -lt $triCount; $i++) {
            $offset = 84 + ($i * 50) + 12 # Skip 12-byte normal vector
            for ($v = 0; $v -lt 3; $v++) {
                $vOffset = $offset + ($v * 12)
                $x = [BitConverter]::ToSingle($bytes, $vOffset)
                $y = [BitConverter]::ToSingle($bytes, $vOffset + 4)
                $z = [BitConverter]::ToSingle($bytes, $vOffset + 8)
                Update-Bounds $x $y $z
            }
        }
    }
    else {
        # Fallback to ASCII STL parser
        foreach ($line in [System.IO.File]::ReadLines($resolvedPath)) {
            $trimmed = $line.Trim()
            if ($trimmed.StartsWith("vertex ")) {
                $parts = $trimmed -split '\s+'
                if ($parts.Count -ge 4) {
                    Update-Bounds ([double]$parts[1]) ([double]$parts[2]) ([double]$parts[3])
                }
            }
        }
    }
}
elseif ($ext -eq ".3mf") {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($resolvedPath)
    try {
        # Parse all .model XML files inside the 3MF archive (handles multi-part 3MFs)
        $modelEntries = $zip.Entries | Where-Object { $_.FullName -like "*.model" }
        foreach ($entry in $modelEntries) {
            $stream = $entry.Open()
            $reader = New-Object System.IO.StreamReader($stream)
            [xml]$xml = $reader.ReadToEnd()
            $reader.Close()
            $stream.Close()

            $vertices = $xml.SelectNodes("//*[local-name()='vertex']")
            foreach ($v in $vertices) {
                $x = [double]$v.GetAttribute("x")
                $y = [double]$v.GetAttribute("y")
                $z = [double]$v.GetAttribute("z")
                Update-Bounds $x $y $z
            }
        }
    }
    finally {
        $zip.Dispose()
    }
}
else {
    throw "Unsupported file format '$ext'. Please provide a .stl or .3mf file."
}

if ([double]::IsInfinity($minX)) {
    throw "Could not extract any mesh vertices from $ModelPath."
}

$dimX = [math]::Round($maxX - $minX, 2)
$dimY = [math]::Round($maxY - $minY, 2)
$dimZ = [math]::Round($maxZ - $minZ, 2)

if ($AddToLibrary) {
    $lib = Get-Content $LibraryPath -Raw | ConvertFrom-Json
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($resolvedPath)
    $slug = ($baseName.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
    if (-not $DisplayName) { $DisplayName = $baseName }

    $relFile = "models/" + [System.IO.Path]::GetFileName($resolvedPath)
    $newEntry = [PSCustomObject]@{
        id                = $slug
        name              = $DisplayName
        file              = $relFile
        raw_dimensions_mm = [PSCustomObject]@{ x = $dimX; y = $dimY; z = $dimZ }
        default_preset    = $DefaultPreset
        color_zones       = @(
            [PSCustomObject]@{ zone = "Primary Body"; default_slot = 1; recommended_material = "flashforge-pla-cf" }
        )
    }

    # Update if ID exists, otherwise append
    $existing = @($lib.models | Where-Object { $_.id -ne $slug })
    $lib.models = $existing + $newEntry
    $lib | ConvertTo-Json -Depth 10 | Set-Content $LibraryPath -Encoding UTF8
    Write-Host "Added/Updated '$DisplayName' ($dimX x $dimY x $dimZ mm) in models\library.json" -ForegroundColor Green
}

[PSCustomObject]@{
    File   = [System.IO.Path]::GetFileName($resolvedPath)
    Format = $ext.ToUpper().TrimStart('.')
    X_mm   = $dimX
    Y_mm   = $dimY
    Z_mm   = $dimZ
}
