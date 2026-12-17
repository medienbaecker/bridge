#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
team=$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject | sed -n 's/.*OU *= *\([A-Z0-9]*\).*/\1/p')
mkdir -p ../build.noindex/ios
xcrun devicectl list devices --json-output ../build.noindex/ios/devices.json >/dev/null
device=$(jq -r '[.result.devices[] | select(.hardwareProperties.reality == "physical" and .connectionProperties.pairingState == "paired")][0].hardwareProperties.udid // empty' ../build.noindex/ios/devices.json)
[ -n "$device" ] || { echo "no paired iPhone found" >&2; exit 1; }
BRIDGE_TEAM=$team xcodegen generate --quiet
xcodebuild -project BridgePhone.xcodeproj -scheme Bridge -destination "id=$device" -derivedDataPath ../build.noindex/ios -allowProvisioningUpdates -quiet build
xcrun devicectl device install app --device "$device" ../build.noindex/ios/Build/Products/Debug-iphoneos/Bridge.app
