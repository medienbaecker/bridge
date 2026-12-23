#!/bin/sh
# Usage: package.sh <out.zip>
set -e
[ -n "$1" ] || { echo "package.sh <out.zip>" >&2; exit 1; }
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
BRIDGE_FEED="${BRIDGE_FEED:-https://apps.medienbaecker.com/bridge/appcast.xml}" ./build.sh --stable --release
codesign --verify --deep build.noindex/Bridge.app
rm -f "$out"
ditto -c -k --norsrc --noextattr --keepParent build.noindex/Bridge.app "$out"
echo "$out"
