#!/usr/bin/env bash
# build.sh — build StepViewer.app for arm64 and/or x86_64
# Usage:
#   ./build.sh arm64            # ARM only
#   ./build.sh x86_64           # Intel only
#   ./build.sh both             # both architectures
#   ./build.sh arm64 --upload   # + upload DMG to GitHub Release
#   ./build.sh both --upload
#   ./build.sh arm64 --register      # local build 
set -euo pipefail

TARGETS="${1:-both}"
UPLOAD=0
REGISTER=1   # 1 = register Quick Look after build (local install), 0 = skip (DMG for distribution)
[[ "${2:-}" == "--upload" ]] && UPLOAD=1
[[ "${2:-}" == "--no-register" ]] && REGISTER=0
[[ "${3:-}" == "--no-register" ]] && REGISTER=0

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

# ---------- Helpers ----------
log()  { printf "\033[1;34m==>\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[!]\033[0m %s\n" "$*"; }
die()  { printf "\033[1;31m[x]\033[0m %s\n" "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
need_cmd() { have "$1" || die "Missing command: $1. Install it and retry."; }

# ---------- Environment check ----------
need_cmd xcodebuild
need_cmd cmake
need_cmd git
need_cmd hdiutil
need_cmd codesign

# ---------- OCCT preparation ----------
# arm64: use Homebrew formula (/opt/homebrew/opt/opencascade)
# x86_64: build from source into vendor/occt-x86_64 (if not present yet)

prepare_occt_arm() {
  log "Checking OCCT for arm64 (Homebrew)"
  local libdir="/opt/homebrew/opt/opencascade/lib"
  if [[ -d "$libdir" ]]; then
    log "OCCT arm64 found: $libdir"
  else
    warn "OCCT arm64 not found, installing via brew..."
    have brew || die "Homebrew not found"
    # brew install downloads the formula (source or bottle) and installs it
    brew install opencascade
  fi
}

prepare_occt_x86_64() {
  local vend="$ROOT/vendor/occt-x86_64"

  # Reuse existing x86_64 build if present and correct architecture
  if [[ -f "$vend/lib/libTKernel.dylib" ]] && \
     lipo -info "$vend/lib/libTKernel.dylib" 2>/dev/null | grep -q x86_64; then
    log "OCCT x86_64 already present: $vend"
    return
  fi

  log "OCCT x86_64 not found — building from source"
  local src="/tmp/occt-src" build="/tmp/occt-build"

  # Clone OCCT sources from GitHub (shallow, pinned tag)
  if [[ ! -d "$src/.git" ]]; then
    log "Cloning OCCT V8_0_2 from GitHub..."
    rm -rf "$src"
    git clone --depth 1 --branch V8_0_2 \
      https://github.com/Open-Cascade-SAS/OCCT.git "$src"
  fi

  # Configure CMake for x86_64 cross-build on Apple Silicon
  log "Configuring CMake (x86_64)..."
  cmake -S "$src" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 \
    -DCMAKE_INSTALL_PREFIX="$vend" \
    -DBUILD_LIBRARY_TYPE=Shared \
    -DBUILD_MODULE_Draw=OFF \
    -DBUILD_MODULE_Visualization=OFF \
    -DUSE_FREETYPE=OFF \
    -DUSE_TBB=OFF \
    -DUSE_TCL=OFF -DUSE_TK=OFF -DUSE_XLIB=OFF

  # Compile and install into vendor/occt-x86_64
  log "Building OCCT (this takes a while)..."
  cmake --build "$build" --config Release -j "$(sysctl -n hw.ncpu)"

  log "Installing OCCT into $vend"
  cmake --install "$build"

  lipo -info "$vend/lib/libTKernel.dylib"
  log "OCCT x86_64 ready"
}

# ---------- Build .app ----------
build_arch() {
  local arch="$1"   # arm64 | x86_64
  local derived="$ROOT/build/$arch"

  log "Building StepViewer.app ($arch)"
  rm -rf "$derived"

  xcodebuild -project "$ROOT/StepViewer.xcodeproj" \
             -scheme StepViewer \
             -configuration Release \
             -xcconfig "$ROOT/StepViewer/OpenCascade.xcconfig" \
             -arch "$arch" \
             MACOSX_DEPLOYMENT_TARGET=11.0 \
             ONLY_ACTIVE_ARCH=NO \
             -derivedDataPath "$derived" \
             clean build

  local app="$derived/Build/Products/Release/StepViewer.app"
  [[ -d "$app" ]] || die ".app not found: $app"
  echo "$app"
}

# ---------- Bundle dylibs ----------
bundle_dylibs() {
  local arch="$1" app="$2"
  local -a search_dirs

  if [[ "$arch" == "arm64" ]]; then
    search_dirs=("/opt/homebrew/opt/opencascade/lib" "/opt/homebrew/lib")
  else
    search_dirs=("$ROOT/vendor/occt-x86_64/lib")
  fi

  local ext="$app/Contents/PlugIns/StepViewerQuickLook.appex"

 
  copy_deps_recursive() {
    local target_bin="$1" fw_dir="$2"
    mkdir -p "$fw_dir"

    local deps
    deps=$(otool -L "$target_bin" | tail -n +2 | awk '{print $1}')

    for dep in $deps; do
 
      case "$dep" in
        /System/*|/usr/lib/*|@rpath/libswift*) continue ;;
      esac

      local base
      base="$(basename "$dep")"
      local found=""

 
      for dir in "${search_dirs[@]}"; do
        if [[ -f "$dir/$base" ]]; then
          found="$dir/$base"
          break
        fi
        local alt="${base/.8.0.dylib/.8.0.2.dylib}"
        if [[ -f "$dir/$alt" ]]; then
          found="$dir/$alt"
          break
        fi
      done

      if [[ -z "$found" && -f "$dep" ]]; then
        found="$dep"
      fi

      [[ -n "$found" ]] || continue

 
      local real_file real_name
      real_file="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$found")"
      real_name="$(basename "$real_file")"

 
      if [[ "$target_bin" == *.dylib ]]; then
        install_name_tool -change "$dep" "@loader_path/$real_name" "$target_bin" 2>/dev/null || true
      else
        install_name_tool -change "$dep" "@executable_path/../Frameworks/$real_name" "$target_bin" 2>/dev/null || true
      fi

 
      if [[ ! -f "$fw_dir/$real_name" ]]; then
        cp -L "$real_file" "$fw_dir/$real_name"
        chmod 755 "$fw_dir/$real_name"
        install_name_tool -id "@loader_path/$real_name" "$fw_dir/$real_name" 2>/dev/null || true
        copy_deps_recursive "$fw_dir/$real_name" "$fw_dir"
      fi
    done
  }

  # 1. Quick Look extension
  if [[ -f "$ext/Contents/MacOS/StepViewerQuickLook" ]]; then
    log "Bundling dylibs into Quick Look extension"
    rm -rf "$ext/Contents/Frameworks"
    copy_deps_recursive "$ext/Contents/MacOS/StepViewerQuickLook" "$ext/Contents/Frameworks"
  fi

  # 2. Main app
  log "Bundling dylibs into main app"
  rm -rf "$app/Contents/Frameworks"
  copy_deps_recursive "$app/Contents/MacOS/StepViewer" "$app/Contents/Frameworks"

  local count
  count=$(find "$app/Contents/Frameworks" -name "*.dylib" 2>/dev/null | wc -l | tr -d ' ')
  [[ "$count" -gt 0 ]] || die "No dylibs in main app"
  log "Main app has $count unique dylibs"
}

# ---------- Code signing ----------

# ---------- Register Quick Look (local install only) ----------
register_quicklook() {
  local app="$1"
  local ext="$app/Contents/PlugIns/StepViewerQuickLook.appex"

  if [[ "$REGISTER" != "1" ]]; then
    log "Skipping Quick Look registration (--no-register)"
    return
  fi

  log "Registering Quick Look extension..."
  pluginkit -a "$ext" 2>/dev/null || true
  pluginkit -e use -i pavel.dolgopolov.StepViewer.StepViewerQuickLook 2>/dev/null || true
  qlmanage -r >/dev/null 2>&1 || true
  qlmanage -r cache >/dev/null 2>&1 || true

  log "Quick Look extension registered"
}

# ---------- Code signing ----------
sign_app() {
  local app="$1"
  local ext="$app/Contents/PlugIns/StepViewerQuickLook.appex"

  local ql_entitlements="$ROOT/StepViewerQuickLook/StepViewerQuickLook.entitlements"
  local app_entitlements="$ROOT/StepViewer/StepViewer.entitlements"

  [[ -f "$ql_entitlements" ]] || die "QL entitlements not found: $ql_entitlements"
  [[ -f "$app_entitlements" ]] || die "App entitlements not found: $app_entitlements"

  log "Cleaning extended attributes..."
  xattr -cr "$app"

  log "Signing all dylibs..."
  find "$app" -name "*.dylib" -print0 | \
    xargs -0 -n1 codesign --force --sign - --timestamp=none

  log "Signing Quick Look extension (with sandbox)..."
  codesign --force --sign - \
    --entitlements "$ql_entitlements" \
    --timestamp=none \
    "$ext"

  log "Signing main app..."
  codesign --force --sign - \
    --entitlements "$app_entitlements" \
    --timestamp=none \
    "$app"

  log "Verifying deep signature..."
  codesign --verify --deep --strict --verbose=2 "$app"

  log "Verifying extension entitlements..."
  codesign -d --entitlements - --xml "$ext" 2>/dev/null | grep -q "com.apple.security.app-sandbox" \
    || die "Extension is missing app-sandbox entitlement"

  log "Signature verified, sandbox present"
}

# ---------- DMG ----------
make_dmg() {
  local arch="$1" app="$2"
  local version
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
             "$app/Contents/Info.plist" 2>/dev/null || echo "0.0.0")"
  local out="$ROOT/StepViewer-v${version}-${arch}.dmg"

  log "Creating DMG: $out"
  rm -rf "$ROOT/dmg-root" "$out"
  mkdir -p "$ROOT/dmg-root"
  cp -R "$app" "$ROOT/dmg-root/"
  ln -s /Applications "$ROOT/dmg-root/Applications"

  hdiutil create -srcFolder "$ROOT/dmg-root" \
    -volname "StepViewer" -format UDZO -ov -o "$out"
  hdiutil verify "$out" >/dev/null

  echo "$out"
}

# ---------- GitHub Release upload ----------
upload_dmg() {
  local dmg="$1" version="$2"
  have gh || die "gh CLI not found"
  log "Uploading $dmg to release v$version"
  if gh release view "v$version" >/dev/null 2>&1; then
    gh release upload "v$version" "$dmg" --clobber
  else
    gh release create "v$version" "$dmg#StepViewer for macOS" \
      --title "StepViewer v$version" --notes "Automated build"
  fi
}

# ---------- Main flow ----------
run_one() {
  local arch="$1"
  if [[ "$arch" == "arm64" ]]; then
    prepare_occt_arm
  else
    prepare_occt_x86_64
  fi

  local app
  app="$(build_arch "$arch" | tail -n1)"
  bundle_dylibs "$arch" "$app"
  sign_app "$app"
  register_quicklook "$app"

  local dmg
  dmg="$(make_dmg "$arch" "$app" | tail -n1)"
  log "Done: $dmg"

  if [[ "$UPLOAD" == "1" ]]; then
    local version
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
               "$app/Contents/Info.plist" 2>/dev/null || echo "0.0.0")"
    upload_dmg "$dmg" "$version"
  fi
}

case "$TARGETS" in
  arm64)  run_one arm64 ;;
  x86_64) run_one x86_64 ;;
  both)
    prepare_occt_arm
    prepare_occt_x86_64
    run_one arm64
    run_one x86_64
    ;;
  *) die "Unknown target: $TARGETS (use arm64 | x86_64 | both)" ;;
esac

log "All builds finished."