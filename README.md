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

### 2. Development Build (Xcode)
1. Open `StepViewer.xcodeproj` in Xcode.
2. Press `⌘R` to build and run in **Debug** mode.

### 3. Standalone Release Build & Quick Look Registration (CLI)

Before compiling the project, you **must** install the **OpenCascade** CAD kernel (and `dylibbundler` for standalone Release builds) via [Homebrew](https://brew.sh):

```bash
brew install opencascade dylibbundler
```

Then, to build a standalone portable `StepViewer.app` (with OpenCascade `.dylib` dependencies bundled into both the main app and the Quick Look extension), re-sign it, and register the Quick Look plugin in macOS, run the following commands from the repository root:

```bash
# 1. Build Release binary (use -arch x86_64 and /usr/local/... paths on Intel Macs)
xcodebuild -project StepViewer.xcodeproj \
           -scheme StepViewer \
           -configuration Release \
           -xcconfig StepViewer/OpenCascade.xcconfig \
           -arch arm64 \
           MACOSX_DEPLOYMENT_TARGET=11.0 \
           ONLY_ACTIVE_ARCH=NO \
           -derivedDataPath ./build \
           clean build
```
APP_BUNDLE="./build/Build/Products/Release/StepViewer.app"
EXT_BUNDLE="\${APP_BUNDLE}/Contents/PlugIns/StepViewerQuickLook.appex"

# 2. Bundle OpenCascade dynamic libraries into the Quick Look extension
mkdir -p "\${EXT_BUNDLE}/Contents/Frameworks"
dylibbundler -od -of -b \
  -x "\${EXT_BUNDLE}/Contents/MacOS/StepViewerQuickLook" \
  -d "\${EXT_BUNDLE}/Contents/Frameworks" \
  -p "@executable_path/../Frameworks/" \
  -s "/opt/homebrew/opt/opencascade/lib" \
  -s "/opt/homebrew/lib"

# 3. Re-sign all bundled dylibs, the Quick Look extension, and the main app bundle
find "\${APP_BUNDLE}" -name "*.dylib" -exec codesign --force --sign - --timestamp=none {} \;
codesign --force --sign - --entitlements StepViewerQuickLook/StepViewerQuickLook.entitlements --timestamp=none "\${EXT_BUNDLE}"
codesign --force --sign - --timestamp=none "\${APP_BUNDLE}"

# 4. Install to /Applications and activate the Quick Look extension
rm -rf /Applications/StepViewer.app
cp -R "\${APP_BUNDLE}" /Applications/
pluginkit -a /Applications/StepViewer.app/Contents/PlugIns/StepViewerQuickLook.appex
pluginkit -e use -i pavel.dolgopolov.StepViewer.StepViewerQuickLook
qlmanage -r
qlmanage -r cache
```

## License

MIT License
