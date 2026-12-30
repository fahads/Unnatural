#!/usr/bin/env bash
# Build Unnatural.app (optimized, ad-hoc signed).
# SDK: $UNNATURAL_SDK, else the macOS 26.5 SDK if present, else the newest
# MacOSX*.sdk in the selected developer directory, else xcrun's default.
# Requires only the Xcode Command Line Tools.
set -euo pipefail

cd "$(dirname "$0")"

VERSION="${UNNATURAL_VERSION:-1.0.0}"
BUNDLE_ID="io.github.fahads.Unnatural"
APP_NAME="Unnatural"
APP_DIR="build/${APP_NAME}.app"
DEPLOYMENT_TARGET="${UNNATURAL_DEPLOYMENT_TARGET:-13.0}"

case "$(uname -m)" in
    arm64) ARCH="arm64" ;;
    x86_64) ARCH="x86_64" ;;
    *) echo "error: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

detect_sdk() {
    if [[ -n "${UNNATURAL_SDK:-}" ]]; then
        printf '%s\n' "$UNNATURAL_SDK"
        return
    fi
    local sdk_dir
    sdk_dir="$(xcode-select -p 2>/dev/null)/SDKs" || sdk_dir=""
    if [[ -d "$sdk_dir" ]]; then
        if [[ -d "$sdk_dir/MacOSX26.5.sdk" ]]; then
            printf '%s\n' "$sdk_dir/MacOSX26.5.sdk"; return
        fi
        local best
        best="$(ls -d "$sdk_dir"/MacOSX*.sdk 2>/dev/null | sort -V | tail -n 1)"
        [[ -n "$best" ]] && { printf '%s\n' "$best"; return; }
    fi
    xcrun --sdk macosx --show-sdk-path
}

SDK="$(detect_sdk)"
[[ -d "$SDK" ]] || { echo "error: SDK not found: $SDK" >&2; exit 1; }
echo "Using SDK: $SDK"
echo "Building ${APP_NAME} ${VERSION} for ${ARCH} (deployment target macOS ${DEPLOYMENT_TARGET})"

rm -rf build
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

# --- Icon ---
ICONSET="build/Unnatural.iconset"
ICON_TMP="$(mktemp -d)"
trap 'rm -rf "$ICON_TMP" "$ICONSET"' EXIT
swiftc Tools/make-icon.swift -sdk "$SDK" -framework AppKit -O -o "$ICON_TMP/make-icon"
"$ICON_TMP/make-icon" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/${APP_NAME}.icns"

# --- App binary ---
swiftc Sources/Unnatural/main.swift -sdk "$SDK" -target "${ARCH}-apple-macos${DEPLOYMENT_TARGET}" \
    -framework AppKit -framework ServiceManagement -O \
    -o "$APP_DIR/Contents/MacOS/${APP_NAME}"

# --- Info.plist ---
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${DEPLOYMENT_TARGET}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# --- Validate ---
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null
test -x "$APP_DIR/Contents/MacOS/${APP_NAME}" || { echo "error: executable missing" >&2; exit 1; }
test -s "$APP_DIR/Contents/Resources/${APP_NAME}.icns" || { echo "error: icon missing" >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/Contents/Info.plist")" == "$BUNDLE_ID" ]] \
    || { echo "error: unexpected CFBundleIdentifier" >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")" == "$VERSION" ]] \
    || { echo "error: unexpected CFBundleShortVersionString" >&2; exit 1; }

# --- Ad-hoc signing & verification ---
codesign --force --sign - --options runtime "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
codesign -dv "$APP_DIR" 2>&1 | head -5

echo "Built $APP_DIR"
