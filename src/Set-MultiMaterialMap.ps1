<#
.SYNOPSIS
    Unpacks a .3mf archive and programmatically configures single-color, multi-color, or multi-material extruder assignments.
#>
param(
    [Parameter(Mandatory=$true)][string]$Input3mf,
    [Parameter(Mandatory=$true)][string]$Output3mf,
    [ValidateSet("SingleColor", "MultiColor", "MultiMaterialSupport")][string]$Mode = "SingleColor",
    [hashtable]$PartExtruderMap = @{},
    [int]$SupportInterfaceExtruder = 0
)

if (-not (Test-Path $Input3mf)) {
    throw "Input .3mf file does not exist: $Input3mf"
}

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("3mf_edit_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempDir | Out-Null

try {
    # .3mf files are standard ZIP archives
    $zipCopy = "$tempDir\archive.zip"
    Copy-Item -Path $Input3mf -Destination $zipCopy
    Expand-Archive -Path $zipCopy -DestinationPath "$tempDir\extracted" -Force
    Remove-Item $zipCopy

    $modelSettingsPath = "$tempDir\extracted\Metadata\model_settings.config"
    $projectSettingsPath = "$tempDir\extracted\Metadata\project_settings.config"

    if (Test-Path $modelSettingsPath) {
        [xml]$xml = Get-Content $modelSettingsPath -Raw
        $objects = $xml.SelectNodes("//object")

        foreach ($obj in $objects) {
            $objId = $obj.GetAttribute("id")
            $extruderNode = $obj.SelectSingleNode("metadata[@key='extruder']")

            $targetSlot = "1"
            if ($Mode -eq "SingleColor") {
                $targetSlot = "1"
            }
            elseif ($PartExtruderMap.ContainsKey($objId)) {
                $targetSlot = [string]$PartExtruderMap[$objId]
            }

            if ($null -ne $extruderNode) {
                $extruderNode.SetAttribute("value", $targetSlot)
            }
            else {
                $newMeta = $xml.CreateElement("metadata")
                $newMeta.SetAttribute("key", "extruder")
                $newMeta.SetAttribute("value", $targetSlot)
                $obj.AppendChild($newMeta) | Out-Null
            }
        }
        $xml.Save($modelSettingsPath)
    }

    # Update project_settings.config JSON if present (for support interface extruder)
    if ((Test-Path $projectSettingsPath) -and ($Mode -eq "MultiMaterialSupport") -and ($SupportInterfaceExtruder -gt 0)) {
        $projJson = Get-Content $projectSettingsPath -Raw | ConvertFrom-Json
        $projJson | Add-Member -NotePropertyName "support_interface_filament" -NotePropertyValue "$SupportInterfaceExtruder" -Force
        $projJson | ConvertTo-Json -Depth 10 | Set-Content $projectSettingsPath -Encoding UTF8
    }

    # Repackage back into .3mf
    $outZip = "$tempDir\repacked.zip"
    Compress-Archive -Path "$tempDir\extracted\*" -DestinationPath $outZip -Force
    Move-Item -Path $outZip -Destination $Output3mf -Force
    Write-Host "Configured $Mode (.3mf) saved to: $Output3mf" -ForegroundColor Cyan
}
finally {
    if (Test-Path $tempDir) {
        Remove-Item -Path $tempDir -Recurse -Force
    }
}
