#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-"$root/dist/Vice City Screensaver.app"}"
identity="${DEVELOPER_ID_APPLICATION:--}"
sign=(--force --options runtime --sign "$identity")
if [[ "$identity" != "-" ]]; then sign+=(--timestamp); fi

if [[ -e "$output" ]]; then
    printf 'Output already exists: %s\n' "$output" >&2
    exit 1
fi

scratch="$(mktemp -d "${TMPDIR:-/tmp}/vice-city-screensaver-build.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcodebuild -project "$root/Extension/CanopyNative.xcodeproj" -scheme CanopyNative \
    -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$scratch/Build" \
    COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO -quiet build

app="$scratch/Vice City Screensaver.app"
extension="$app/Contents/Extensions/CanopyNative.appex"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Extensions"
ditto "$scratch/Build/Build/Products/Release/CanopyNative.appex" "$extension"
resources="$extension/Contents/Resources"
mkdir -p "$resources"
cp "$root/Canopy.metal" "$root/Resources/LightPoster.jpg" "$root/Extension/LICENSE-Phosphene" "$resources/"
cp -R "$root/Extension/Localizations/"*.lproj "$resources/"
cp "$root/Resources/Canopy.icns" "$root/LICENSE" "$app/Contents/Resources/"
cp "$root/AppInfo.plist" "$app/Contents/Info.plist"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -O -parse-as-library -sdk "$sdk" -target "$arch-apple-macos26.0" \
        -module-cache-path "$scratch/Modules" "$root/Setup.swift" -o "$scratch/setup-$arch"
done
xcrun lipo -create "$scratch/setup-arm64" "$scratch/setup-x86_64" -output "$app/Contents/MacOS/CanopySetup"

codesign "${sign[@]}" --entitlements "$root/Extension.entitlements" "$extension"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
mkdir -p "$(dirname "$output")"
mv "$app" "$output"
printf 'Built %s\n' "$output"
