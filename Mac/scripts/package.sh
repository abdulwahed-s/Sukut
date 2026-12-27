#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' "The Sukut disk image must be created on macOS." >&2
    exit 1
fi
arch="${1:-$(uname -m)}"
case "$arch" in
  arm64|x86_64|universal) ;;
  *) printf '%s\n' "Usage: bash Mac/scripts/package.sh [arm64|x86_64|universal]" >&2; exit 2 ;;
esac
app="$PWD/build/$arch/out/Sukut.app"
if [ ! -d "$app" ]; then printf 'Build %s first.\n' "$app" >&2; exit 1; fi
/usr/bin/codesign --verify --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
mkdir -p dist
dmg="$PWD/dist/Sukut-$version-mac-$arch.dmg"
stage=$(mktemp -d "$PWD/build/dmg.XXXXXX")
trap 'rm -f "$stage/Applications"; rm -rf "$stage/Sukut.app"; rmdir "$stage"' EXIT
/usr/bin/ditto "$app" "$stage/Sukut.app"
ln -s /Applications "$stage/Applications"
/usr/bin/hdiutil create -ov -volname Sukut -srcfolder "$stage" -format UDZO "$dmg"
/usr/bin/hdiutil verify "$dmg"
(cd dist && /usr/bin/shasum -a 256 "$(basename "$dmg")") > "$dmg.sha256"
printf 'Created %s\n' "$dmg"
