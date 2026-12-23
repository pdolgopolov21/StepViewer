# StepViewer for macOS

A lightweight, native macOS 3D CAD and mesh viewer built with **SwiftUI**, **SceneKit**, and **OpenCascade (OCCT)**.

![StepViewer Screenshot](docs/screenshot.png)

## Features

- **Supported Formats:**
  - **STEP** (`.step`, `.stp`) with surface/assembly colors and smooth normal shading via OpenCascade XDE.
  - **STL** (`.stl`) via Apple Model I/O.
  - **OBJ** (`.obj`) with `.mtl` material support via Apple Model I/O.
- **Native macOS Integration:**
  - Drag & drop files directly into the window.
  - Open files via Finder (`Open With...` / double-click).
  - Command-line support (`StepViewer /path/to/model.step`).
- **Viewport Controls:**
  - Auto-centering and camera framing for any model scale.
  - Toggleable dark graphite background with adaptive CAD grid (`⌘G`).
  - Orbit, pan, and zoom camera controls.

## Requirements

- macOS 11.0 (Big Sur) or later (Apple Silicon or Intel)
- Xcode 15.0 or later
- [Homebrew](https://brew.sh)

## Building from Source

1. **Install dependencies via Homebrew:**
   ```bash
   brew install opencascade dylibbundler
   ```

2. **Clone the repository:**
   ```bash
   git clone https://github.com
   cd StepViewer
   ```

3. **Configure Paths in Xcode (if needed):**
   - Open `StepViewer.xcodeproj`.
   - Default search paths are configured for Apple Silicon (`/opt/homebrew/include/opencascade` and `/opt/homebrew/lib`).
   - If you are building on an **Intel Mac**, update **Header Search Paths** and **Library Search Paths** in *Build Settings* to `/usr/local/include/opencascade` and `/usr/local/lib`.

4. **Build and Run:**
   - Press `⌘R` in Xcode to build and run in Debug mode.
   - To create a standalone portable app bundle, build using the **Release** configuration (`Product → Archive` or `xcodebuild -configuration Release`). The build script will automatically bundle and sign all required OpenCascade `.dylib` dependencies inside `StepViewer.app/Contents/Frameworks`.

## Command-Line Usage

You can launch `StepViewer` directly from the terminal and pass a file path:

```bash
/Applications/StepViewer.app/Contents/MacOS/StepViewer /path/to/part.step
```

## Note on Gatekeeper (Unsigned Builds)

Pre-built releases are signed with an ad-hoc / personal certificate. If macOS displays a warning when opening the downloaded app for the first time, right-click `StepViewer.app` and select **Open**, or run:

```bash
xattr -cr /Applications/StepViewer.app
```

## License

MIT License
