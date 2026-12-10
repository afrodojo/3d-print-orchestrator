# 3D Print Orchestrator

A modular PowerShell + local Web GUI toolkit for managing 3D models, validating printer/nozzle compatibility (such as **PLA-CF** on Hardened Steel nozzles), auto-scaling oversized exports (like **Tripo AI** meshes) to fit your build volume, and configuring **Single-Color**, **Multi-Color (FlashSwap)**, and **Multi-Material** `.3mf` projects for **Orca-Flashforge**.

## Repository Structure

```text
3d-print-orchestrator/
├── profiles/
│   ├── printers/       # Build volume, toolhead count, and nozzle hardness definitions
│   ├── materials/      # Filament temperatures, colors, and abrasive requirements
│   └── presets/        # Layer height, infill, and tree support presets
├── models/
│   └── library.json    # Catalog of your STL/3MF models and color zone mappings
├── src/
│   ├── Invoke-ModelPrep.ps1       # Validates nozzles & computes exact fit scale %
│   ├── Set-MultiMaterialMap.ps1   # Edits .3mf XML/JSON for Single/Multi-Color/Support
│   ├── Invoke-HeadlessSlice.ps1   # Runs Orca-Flashforge CLI to slice & export .3mf
│   └── Start-Dashboard.ps1        # Zero-dependency local Web GUI (http://localhost:8080)
└── web/
    └── index.html      # Browser dashboard UI
```

## Quick Start

### 1. Launch the Local Web GUI
Open PowerShell in the repository root and run:
```powershell
.\src\Start-Dashboard.ps1
```
This opens `http://localhost:8080` in your browser with zero external dependencies (uses native .NET `HttpListener`).

### 2. Scale & Validate a Model via CLI
Calculate the exact uniform scale percentage for your **Flashforge Creator 5 Pro** (235 mm) or **Adventurer 5M Pro** (220 mm):
```powershell
.\src\Invoke-ModelPrep.ps1 `
  -PrinterId "flashforge-creator-5-pro" `
  -RawX 475.53 -RawY 406.95 -RawZ 980.62 `
  -MaterialIds "flashforge-pla-cf","translucent-petg"
```

### 3. Map Colors & Slice Headlessly
Configure a `.3mf` file for **SingleColor**, **MultiColor** (FlashSwap slots 1–4), or **MultiMaterialSupport**, then slice via Orca-Flashforge CLI:
```powershell
.\src\Invoke-HeadlessSlice.ps1 `
  -ModelPath ".\models\warrior_statue.3mf" `
  -PrinterId "flashforge-creator-5-pro" `
  -PresetId "statue-high-detail" `
  -MaterialIds "flashforge-pla-cf","generic-pla","translucent-petg" `
  -Mode "MultiColor"
```
