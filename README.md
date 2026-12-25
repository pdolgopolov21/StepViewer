# StepViewer for macOS

A fast, lightweight, native macOS 3D CAD, mesh, toolpath, and PCB viewer built with **SwiftUI**, **SceneKit**, and **OpenCascade (OCCT)**.

![StepViewer Screenshot](docs/screenshot1.png)

![StepViewer Screenshot](docs/screenshot2.png)

## Features

### Supported Formats

| Category | Formats | Description |
| :--- | :--- | :--- |
| **CAD** | **STEP** (`.step`, `.stp`) | Full B-Rep 3D geometry with XDE surface/assembly colors and smooth normal shading via OpenCascade. |
| **CAD** | **IGES** (`.igs`, `.iges`) | 2D/3D CAD import. |
| **CAD** | **BREP** (`.brep`) | OpenCascade native B-Rep format. |
| **Mesh** | **STL & OBJ** (`.stl`, `.obj`) | Native mesh rendering with `.mtl` material support via Apple Model I/O. |
| **Mesh** | **PLY, 3DS, DAE** (`.ply`, `.3ds`, `.dae`) | Additional mesh and scene formats. |
| **Toolpath** | **G-code** (`.gcode`, `.nc`, `.tap`) | Toolpath visualization distinguishing extrusion paths and travel moves, with a per-layer Z-height slider. |
| **2D/3D Drawing** | **DXF** (`.dxf`) | 2D/3D CAD drawings with automatic closed-loop surface stitching, `3DFACE` support, and contour rendering. |
| **PCB** | **Gerber & Excellon** (`.gbr`, `.ger`, `.gtl`, `.gbl`, `.gts`, `.gbs`, `.gto`, `.gbo`, `.drl`) | PCB trace, pad, and drill hole preview. |

### Viewing & Navigation

- **Wireframe Mode (`Z`)** — Line rendering of the mesh.
- **X-Ray Mode (`X`)** — Semi-transparent tinted view with enhanced contrast for inspecting internal geometry.
- **Measure Distance (`M`)** — Engineering snapping to **vertices**, **edge midpoints**, **hole centers**, and **surfaces**; on-screen readout with `ΔX` / `ΔY` / `ΔZ` and copy-to-clipboard.
- **Orthographic / Perspective (`P`)** — Toggle camera projection.
- **Camera Presets** — `R` (Isometric), `1`–`6` (Front, Back, Left, Right, Top, Bottom).
- **Dark Grid Background (`⌘G`)** — Toggleable dark graphite background with adaptive CAD grid.
- **Model Information (`⌘I`)** — Exact bounding dimensions (`X × Y × Z` in mm), mesh volume (`cm³`), and estimated print weight (100% solid PLA & ~20% infill) with one-click copy.

### Export

- **Mesh Export** — STL (binary), OBJ, PLY, USDZ, DAE.
- **CAD Export** — STEP, IGES, BREP (with optional topology repair) when the source is a CAD file.
- **G-code → Mesh** — Converts toolpath line segments into a volumetric mesh (extrusion paths only; travel/rapid moves excluded), allowing G-code to be exported to STL/OBJ and inspected in any 3D viewer.
- **Screenshot Export** — PNG (`⇧⌘S`).

### Native macOS & CLI Workflow

- **Quick Look Extension** — Press **Spacebar** in Finder to preview `.step`, `.stp`, `.gcode`, `.dxf`, and `.gbr` files without opening the app.
- **Flexible Opening** — Drag & drop files into the window, open via Finder (**Open With…**), or launch directly from the terminal.
- **Headless CLI Mode** — Batch conversion and model inspection without opening the GUI.

---

## Installation

### Option 1: Install via Homebrew (Recommended)

```bash
brew tap pdolgopolov21/stepviewer
brew install --cask stepviewer
```

> **Note:** This automatically installs `StepViewer.app`, registers the Quick Look extension, removes Gatekeeper quarantine, and links the `stepviewer` CLI command.

### Option 2: Download DMG Release

1. Download the latest `.dmg` for Apple Silicon (`arm64`) or Intel (`x86_64`) from the [Releases](https://github.com/pdolgopolov21/StepViewer/releases) page.
2. Drag `StepViewer.app` to your `/Applications` folder and launch it once.
3. If macOS Gatekeeper warns about an unidentified developer, right-click `StepViewer.app` → **Open**, or run:

```bash
xattr -cr /Applications/StepViewer.app
```

---

## Command-Line Usage (CLI)

If installed manually via DMG, link the CLI binary first:

```bash
sudo ln -sf /Applications/StepViewer.app/Contents/MacOS/StepViewer /usr/local/bin/stepviewer
```

### Common Commands

```bash
# Show help and options
stepviewer --help

# Show version
stepviewer --version

# Print dimensions, volume, and estimated print weight without opening GUI
stepviewer -i /path/to/part.step

# Open a file in the 3D viewer window
stepviewer /path/to/part.step

# Convert a single file to another format
stepviewer part.step -o part.stl

# Convert a G-code toolpath to a mesh (STL/OBJ)
stepviewer print.gcode -o print_mesh.stl

# Batch convert multiple files into an output directory
stepviewer *.step --export-dir ./stl_output --format stl

# Batch convert without topology repair
stepviewer *.step --export-dir ./out --format obj --no-repair
```

---

## Building from Source

### Requirements

- **macOS 11.0 (Big Sur)** or later (Apple Silicon or Intel)
- **Xcode 15.0** or later
- **Homebrew**

### Development Build (Xcode)

1. Install the OpenCascade CAD kernel and `dylibbundler` via Homebrew:

   ```bash
   brew install opencascade dylibbundler
   ```

2. Open `StepViewer.xcodeproj` in Xcode.
3. Press `⌘R` to build and run in Debug mode.

### Standalone Release Build & Quick Look Registration (CLI)

From the repository root, make the build script executable and run it with the desired target architecture:

```bash
chmod +x build.sh

# Apple Silicon (arm64)
./build.sh arm64

# Intel (x86_64) — builds OCCT from source on first run
./build.sh x86_64

# Both architectures + local Quick Look registration
./build.sh both --register

# Both architectures without local Quick Look registration (for DMG distribution)
./build.sh both --no-register
```

#### What `build.sh` Does Automatically:

- Installs or builds the required OpenCascade libraries for the requested architecture (`arm64` via Homebrew, `x86_64` from source into `vendor/occt-x86_64`).
- Builds `StepViewer.app` using `xcodebuild`.
- Bundles all OpenCascade `.dylib` dependencies into both the main app and the Quick Look extension (including transitive dependencies and short-name symlinks).
- Re-signs all bundled dylibs, the Quick Look extension, and the main app bundle.
- Registers the Quick Look extension locally (unless `--no-register` is passed).
- Produces `StepViewer-v<version>-<arch>.dmg` in the repository root.

> **Note on Code Signing:** Ad-hoc signed builds (signed with `--sign -`, without an Apple Developer ID) may be rejected by Gatekeeper. If macOS warns about an unidentified developer, right-click `StepViewer.app` → **Open**, or run `xattr -cr /Applications/StepViewer.app`. For reliable distribution, sign and notarize the app with a Developer ID certificate.

---

## License

Copyright (c) 2026 Pavel Dolgopolov. Licensed under the MIT License.
