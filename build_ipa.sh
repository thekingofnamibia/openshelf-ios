#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
cd "$ROOT"

: "${THEOS:=$HOME/theos}"
export THEOS

if [ ! -d "$THEOS/sdks/iPhoneOS10.3.sdk" ]; then
    echo "ERROR: Missing $THEOS/sdks/iPhoneOS10.3.sdk. Install the iPhoneOS 10.3 SDK first." >&2
    exit 1
fi

make clean
make package FINALPACKAGE=1

IPA_FILE="$(find packages -maxdepth 1 -type f -name '*.ipa' -print | sort | tail -n 1)"
if [ -z "$IPA_FILE" ]; then
    echo "ERROR: Theos did not create an IPA package." >&2
    exit 1
fi

OUT="$ROOT/OpenShelf.ipa"
cp "$IPA_FILE" "$OUT"
unzip -t "$OUT" >/dev/null

CHECK_DIR="$(mktemp -d)"
trap 'rm -rf "$CHECK_DIR"' EXIT
unzip -q "$OUT" -d "$CHECK_DIR"
APP="$CHECK_DIR/Payload/OpenShelf.app"
BIN="$APP/OpenShelf"

[ -d "$APP" ] || { echo "ERROR: Payload/OpenShelf.app is missing." >&2; exit 1; }
[ -f "$BIN" ] || { echo "ERROR: OpenShelf executable is missing." >&2; exit 1; }
[ -f "$APP/Info.plist" ] || { echo "ERROR: Info.plist is missing." >&2; exit 1; }
for icon in Icon-60@2x.png Icon-60@3x.png Icon-29@2x.png; do
    [ -f "$APP/$icon" ] || { echo "ERROR: $icon is missing from the app bundle." >&2; exit 1; }
done

echo "Binary architectures:"
lipo -info "$BIN"
lipo "$BIN" -verify_arch armv7 arm64

MINIMUM_OS="$(plutil -extract MinimumOSVersion raw -o - "$APP/Info.plist")"
echo "Minimum iOS version: $MINIMUM_OS"
[ "$MINIMUM_OS" = "10.0" ] || { echo "ERROR: Expected MinimumOSVersion 10.0." >&2; exit 1; }

echo "Created and validated: $OUT"
