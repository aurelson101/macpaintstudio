#!/bin/zsh
# Publishes a GitHub release of MacPaint Studio.
#   scripts/release.sh 1.1.0 [notes.md]
# 1. sets the version in Sources/PaintCore/AppIdentity.swift (single source of truth)
# 2. runs the tests, builds the universal app (release build, no QA hooks)
# 3. packages it as a DMG, commits the version bump, tags vX.Y.Z, pushes and publishes the DMG
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:?"usage: scripts/release.sh X.Y.Z [notes.md]"}
NOTES=${2:-}
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version must look like 1.2.3"; exit 1; }
[[ -z "$NOTES" || -r "$NOTES" ]] || { echo "Cannot read release notes: $NOTES"; exit 1; }
TAG="v$VERSION"
git diff --quiet && git diff --cached --quiet || { echo "Commit or stash your changes first."; exit 1; }
git rev-parse "$TAG" >/dev/null 2>&1 && { echo "Tag $TAG already exists."; exit 1; }

echo "▸ Version $VERSION"
sed -i '' -E "s/(static let version = \")[^\"]*(\")/\1$VERSION\2/" Sources/PaintCore/AppIdentity.swift

echo "▸ Tests"
swift test || { echo "Tests failed"; git restore -- Sources/PaintCore/AppIdentity.swift; exit 1; }

echo "▸ Build"
ARCHS="arm64 x86_64" QA=0 scripts/build_app.sh
APP_NAME=$(grep -E 'static let name = ' Sources/PaintCore/AppIdentity.swift | sed -E 's/.*= "(.*)"/\1/')
DMG="dist/MacPaintStudio-$VERSION-macOS-universal.dmg"
(
  STAGING=$(mktemp -d)
  trap 'rm -rf "$STAGING"' EXIT
  ditto "dist/$APP_NAME.app" "$STAGING/$APP_NAME.app"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -ov -format UDZO -volname "$APP_NAME" -srcfolder "$STAGING" "$DMG"
)
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
hdiutil verify "$DMG" >/dev/null
echo "▸ $DMG ($SHA)"

if ! git diff --quiet; then
  git commit -qam "Release $TAG"
fi
git tag -a "$TAG" -m "$APP_NAME $VERSION"
git push -q --atomic origin HEAD "$TAG"

BODY=$(mktemp)
{
  [[ -n "$NOTES" ]] && cat "$NOTES" && echo
  echo "### Téléchargement / Download"
  echo "\`$(basename "$DMG")\` — application universelle (Apple Silicon + Intel), macOS 13 ou ultérieur."
  echo "Ouvrez le DMG et glissez MacPaint Studio dans Applications."
  echo "Open the DMG and drag MacPaint Studio into Applications."
  echo
  echo "L'app utilise une signature ad hoc. Si macOS bloque le premier lancement, consultez [l'assistance Apple](https://support.apple.com/fr-fr/102445)."
  echo "The app is ad-hoc signed. If macOS blocks the first launch, see [Apple Support](https://support.apple.com/en-us/102445)."
  echo
  echo "SHA-256 : \`$SHA\`"
} > "$BODY"
gh release create "$TAG" "$DMG" --title "$APP_NAME $VERSION" --notes-file "$BODY"
rm -f "$BODY"
echo "✔ Release $TAG published"
