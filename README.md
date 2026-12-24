# StepViewer for macOS

A fast, lightweight, native macOS 3D CAD, mesh, toolpath, and PCB viewer built with **SwiftUI**, **SceneKit**, and **OpenCascade (OCCT)**.

![StepViewer Screenshot](docs/screenshot.png)

## Features

- **Wide Format Support:**
  - **STEP** (`.step`, `.stp`) — Full 3D geometry with surface/assembly colors and smooth normal shading via OpenCascade XDE.
  - **STL & OBJ** (`.stl`, `.obj`) — Native mesh rendering with `.mtl` material support via Apple Model I/O.
  - **G-code** (`.gcode`, `.nc`, `.tap`) — Toolpath visualization distinguishing extrusion paths and travel moves.
  - **DXF** (`.dxf`) — 2D/3D CAD drawings with automatic closed-loop surface stitching, `3DFACE` support, and contour rendering.
  - **Gerber & Excellon** (`.gbr`, `.ger`, `.gtl`, `.gbl`, `.gts`, `.gbs`, `.gto`, `.gbo`, `.drl`) — PCB trace, pad, and drill hole preview.
- **macOS Quick Look Extension:**
  - Press **Spacebar** in Finder to preview `.step`, `.stp`, `.gcode`, `.dxf`, and `.gbr` files directly without opening the app.
- **3D Printing Model Info (`⌘I`):**
  - Calculates exact bounding dimensions (`X × Y × Z` in mm), mesh volume (`cm³`), and estimated print weight (100% solid PLA & ~20% infill) with one-click copy.
- **Native macOS & CLI Workflow:**
  - Drag & drop files into the window, open via Finder (`Open With...`), or run directly from the terminal (`stepviewer -i part.step`).
  - Toggleable dark graphite background with adaptive CAD grid (`⌘G`).

## Installation

### Option 1: Install via Homebrew (Recommended)

```bash
brew tap pdolgopolov21/stepviewer
brew install --cask stepviewer
```
*(This automatically installs `StepViewer.app`, registers the Quick Look extension, removes Gatekeeper quarantine, and links the `stepviewer` CLI command).*

### Option 2: Download DMG Release

1. Download the latest `.dmg` for **Apple Silicon (`arm64`)** or **Intel (`x86_64`)** from the [Releases](https://github.com/pdolgopolov21/StepViewer/releases) page.
2. Drag `StepViewer.app` to your `/Applications` folder and launch it once.
3. If macOS Gatekeeper warns about an unidentified developer, right-click `StepViewer.app` → **Open**, or run:
   ```bash
   xattr -cr /Applications/StepViewer.app
   ```

## Command-Line Usage (CLI)

If installed via Homebrew (or linked via `sudo ln -sf /Applications/StepViewer.app/Contents/MacOS/StepViewer /usr/local/bin/stepviewer`):

```bash
# Show help and options
stepviewer --help

# Print dimensions, volume, and estimated print weight without opening GUI
stepviewer -i /path/to/part.step

# Open a file in the 3D viewer window
stepviewer /path/to/part.step
```

## Building from Source

### Requirements
- macOS 11.0 (Big Sur) or later (Apple Silicon or Intel)
- Xcode 15.0 or later
- [Homebrew](https://brew.sh)

### Steps
1. **Install dependencies:**
   ```bash
   brew install opencascade dylibbundler
   ```
2. **Clone and open in Xcode:**
   ```bash
   git clone https://github.com/pdolgopolov21/StepViewer.git
   cd StepViewer
   open StepViewer.xcodeproj
   ```
3. **Build:**
   - Press `⌘R` to build and run in Debug mode.
   - To build a standalone portable bundle (with OpenCascade `.dylib` dependencies bundled into both `StepViewer.app` and `StepViewerQuickLook.appex`), build using the **Release** configuration (`Product → Archive` or `xcodebuild -configuration Release`).

## License

MIT License
