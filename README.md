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

1. Before compiling the project, install the **OpenCascade** CAD kernel and `dylibbundler` via [Homebrew](https://brew.sh):

   ```bash
   brew install opencascade dylibbundler
   ```

2. Open `StepViewer.xcodeproj` in Xcode.
3. Press `⌘R` to build and run in **Debug** mode.

### 3. Standalone Release Build & Quick Look Registration (CLI)

From the repository root, make the build script executable and run it with the desired target architecture:

```bash
chmod +x build.sh

# Apple Silicon (arm64)
./build.sh arm64

# Intel (x86_64) — builds OCCT from source on first run
./build.sh x86_64

# Both architectures and registration plugin
./build.sh both --register

```

The script automatically:

- installs or builds the required OpenCascade libraries for the requested architecture (`arm64` via Homebrew, `x86_64` from source into `vendor/occt-x86_64`),
- builds `StepViewer.app` with `xcodebuild`,
- bundles all OpenCascade `.dylib` dependencies into both the main app and the Quick Look extension,
- re-signs all bundled dylibs, the Quick Look extension, and the main app bundle,
- produces `StepViewer-v<version>-<arch>.dmg` in the repository root.

**Option 3: Re-sign the extension and reset Quick Look (if Option 1/2 do not work)**

If the extension is still not picked up, re-sign the Quick Look extension with its sandbox entitlements, re-sign the bundled dylibs inside it, and reset the Quick Look/PlugInKit caches. Run the following commands one after another (from any directory):

```bash
# 1. Re-sign the extension with the correct entitlements
codesign --force --sign - \
  --entitlements /Users/paveld/Documents/Development/StepViewerSwift/StepViewer/StepViewerQuickLook/StepViewerQuickLook.entitlements \
  --timestamp=none \
  /Applications/StepViewer.app/Contents/PlugIns/StepViewerQuickLook.appex

# 2. Re-sign all dylibs inside the extension
find /Applications/StepViewer.app/Contents/PlugIns/StepViewerQuickLook.appex -name "*.dylib" -print0 | \
  xargs -0 -n1 codesign --force --sign - --timestamp=none

# 3. Verify that the sandbox entitlement is present
codesign -d --entitlements :- /Applications/StepViewer.app/Contents/PlugIns/StepViewerQuickLook.appex 2>&1

# 4. Re-register the extension and reset Quick Look caches
pluginkit -e use -i pavel.dolgopolov.StepViewer.StepViewerQuickLook
qlmanage -r
qlmanage -r cache
killall -9 quicklookd com.apple.quicklook.ThumbnailsAgent pkd 2>/dev/null
```

> Replace the path in step 1 with the actual location of `StepViewerQuickLook.entitlements` in your checkout (for example, `$PWD/StepViewerQuickLook/StepViewerQuickLook.entitlements` if you are in the repository root).

After step 4, wait a few seconds and press Space on a `.step` file in Finder. You can verify registration with:

```bash
pluginkit -m -A -D -v -i pavel.dolgopolov.StepViewer.StepViewerQuickLook
```

A line starting with `+` and the path to `StepViewerQuickLook.appex` means the extension is active.

> **Note:** Ad-hoc signed builds (signed with `--sign -`, without an Apple Developer ID) may be rejected by Gatekeeper or removed from the PlugInKit registry by macOS. If the extension disappears after a while, re-run the commands above, or build and sign the app with a Developer ID certificate and notarize it for reliable distribution.
