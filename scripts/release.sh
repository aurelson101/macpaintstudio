#!/bin/zsh
# Publishes a GitHub release of MacPaint Studio.
#   scripts/release.sh 1.1.0 [notes.md]
# 1. sets the version in Sources/PaintCore/AppIdentity.swift (single source of truth)
# 2. runs the tests, builds the universal app (release build, no QA hooks)
# 3. zips it, commits the version bump, tags vX.Y.Z, pushes, creates the GitHub release with the zip
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:?"usage: scripts/release.sh X.Y.Z [notes.md]"}
NOTES=${2:-}
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version must look like 1.2.3"; exit 1; }
TAG="v$VERSION"
git diff --quiet && git diff --cached --quiet || { echo "Commit or stash your changes first."; exit 1; }
git rev-parse "$TAG" >/dev/null 2>&1 && { echo "Tag $TAG already exists."; exit 1; }

echo "▸ Version $VERSION"
sed -i '' -E "s/(static let version = \")[^\"]*(\")/\1$VERSION\2/" Sources/PaintCore/AppIdentity.swift

echo "▸ Tests"
swift test 2>&1 | grep -E "Test run|✘" | tail -3
swift test >/dev/null 2>&1 || { echo "Tests failed"; git checkout Sources/PaintCore/AppIdentity.swift; exit 1; }

echo "▸ Build"
scripts/build_app.sh | tail -1
APP_NAME=$(grep -E 'static let name = ' Sources/PaintCore/AppIdentity.swift | sed -E 's/.*= "(.*)"/\1/')
ZIP="dist/MacPaintStudio-$VERSION-macOS-universal.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "dist/$APP_NAME.app" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
echo "▸ $ZIP ($SHA)"

if ! git diff --quiet; then
  git commit -qam "Release $TAG"
fi
git tag -a "$TAG" -m "$APP_NAME $VERSION"
git push -q origin HEAD "$TAG"

BODY=$(mktemp)
{
  [[ -n "$NOTES" ]] && cat "$NOTES" && echo
  echo "### Téléchargement / Download"
  echo "\`$(basename "$ZIP")\` — application universelle (Apple Silicon + Intel), macOS 13 ou ultérieur."
  echo
  echo "L'app est signée localement (ad hoc), pas notarisée : au premier lancement, clic droit › Ouvrir."
  echo "Ad-hoc signed, not notarized: on first launch, right-click › Open."
  echo
  echo "SHA-256 : \`$SHA\`"
} > "$BODY"
gh release create "$TAG" "$ZIP" --title "$APP_NAME $VERSION" --notes-file "$BODY"
rm -f "$BODY"
echo "✔ Release $TAG published"
