#!/bin/zsh
# Builds a universal (arm64 + x86_64) MacPaint Studio.app into ./dist
# Requires only the Xcode Command Line Tools.
#   scripts/build_app.sh            → universal release build
#   ARCHS="arm64" scripts/build_app.sh  → single architecture
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

# Name / identifiers come from the single source of truth: Sources/PaintCore/AppIdentity.swift
ident() { grep -E "static let $1 = " Sources/PaintCore/AppIdentity.swift | sed -E 's/.*= "(.*)"/\1/'; }
APP_NAME=$(ident name)
BUNDLE_ID=$(ident bundleIdentifier)
VERSION=$(ident version)
PROJ_EXT=$(ident projectExtension)
PROJ_UTI=$(ident projectUTI)
ARCHS=${ARCHS:-"arm64 x86_64"}
# QA=1 compiles the scripted snapshot hooks (MPS_SNAPSHOT / MPS_SCRIPT). Never set it for a release.
SWIFT_FLAGS=()
[[ "${QA:-0}" == "1" ]] && SWIFT_FLAGS=(-Xswiftc -DQA_HOOKS) && echo "▸ QA build (snapshot hooks enabled)"
EXE=MacPaintStudio

APP="$ROOT/dist/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

BINS=()
for arch in ${=ARCHS}; do
  echo "▸ Building $arch…"
  swift build -c release --triple "$arch-apple-macosx13.0" "${SWIFT_FLAGS[@]}" 2>&1 | grep -E "error|warning: unre|Compiling MacPaint|Build" || true
  BINDIR=$(swift build -c release --triple "$arch-apple-macosx13.0" "${SWIFT_FLAGS[@]}" --show-bin-path)
  [[ -f "$BINDIR/$EXE" ]] || { echo "Build failed for $arch"; exit 1; }
  mkdir -p "$ROOT/.build/universal/$arch"
  cp "$BINDIR/$EXE" "$ROOT/.build/universal/$arch/$EXE"
  BINS+=("$ROOT/.build/universal/$arch/$EXE")
  RES_BUNDLE="$BINDIR/${EXE}_${EXE}.bundle"
done

echo "▸ Creating universal binary"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/$EXE"
lipo -info "$APP/Contents/MacOS/$EXE"
cp -R "$RES_BUNDLE" "$APP/Contents/Resources/"

echo "▸ Icon"
ICONSET="$ROOT/.build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift scripts/make_icon.swift "$ROOT/.build/icon1024.png" >/dev/null
for s in 16 32 128 256 512; do
  sips -z $s $s "$ROOT/.build/icon1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); sips -z $d $d "$ROOT/.build/icon1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

IMAGE_TYPES=(public.svg-image public.png public.jpeg com.microsoft.bmp com.compuserve.gif public.tiff public.heic public.heif org.webmproject.webp com.microsoft.ico com.adobe.pdf)
TYPES_XML=""
for t in $IMAGE_TYPES; do TYPES_XML+="<string>$t</string>"; done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>CFBundleLocalizations</key><array><string>fr</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSHumanReadableCopyright</key><string>Code original. Aucune ressource tierce propriétaire.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>$APP_NAME Project</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>$PROJ_UTI</string></array>
      <key>NSDocumentClass</key><string>PaintDocument</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Image</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array>$TYPES_XML</array>
      <key>NSDocumentClass</key><string>PaintDocument</string>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>$PROJ_UTI</string>
      <key>UTTypeDescription</key><string>$APP_NAME Project</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>$PROJ_EXT</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

echo "▸ Ad-hoc code signature (local use; use a Developer ID + notarization for distribution)"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose=1 "$APP"
echo "✔ $APP"
