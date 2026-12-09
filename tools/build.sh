#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-"$root/dist/Vice City Screensaver.app"}"
identity="${DEVELOPER_ID_APPLICATION:--}"
sign=(--force --sign "$identity")
# Ad hoc binaries have no Team ID for hardened runtime library validation.
if [[ "$identity" != "-" ]]; then sign+=(--options runtime --timestamp); fi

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
cp "$root/LICENSE" "$app/Contents/Resources/"
cp -R "$root/Resources/Localizations/"*.lproj "$app/Contents/Resources/"
cp "$root/AppInfo.plist" "$app/Contents/Info.plist"
# Compile every system appearance and use the icon identifiers emitted by Xcode.
xcrun actool "$root/Resources/Canopy.icon" --platform macosx --target-device mac \
    --minimum-deployment-target 26.0 --app-icon Canopy --compile "$app/Contents/Resources" \
    --output-partial-info-plist "$scratch/icon.plist"
/usr/libexec/PlistBuddy -c "Merge \"$scratch/icon.plist\"" "$app/Contents/Info.plist"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
version=2.10.1
archive="$root/Build/Sparkle-$version.tar.xz"
checksum=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
if [[ ! -f "$archive" || "$(shasum -a 256 < "$archive" | cut -d' ' -f1)" != "$checksum" ]]; then
    mkdir -p "$root/Build"
    curl --fail --location --retry 2 -o "$scratch/sparkle.tar.xz" \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
    echo "$checksum  $scratch/sparkle.tar.xz" | shasum -a 256 -c -
    mv "$scratch/sparkle.tar.xz" "$archive"
fi
frameworks="$app/Contents/Frameworks"
mkdir -p "$frameworks"
tar -xf "$archive" -C "$frameworks" Sparkle.framework
tar -xOf "$archive" LICENSE > "$app/Contents/Resources/Sparkle-LICENSE"
sparkle="$frameworks/Sparkle.framework/Versions/B"
# Fill gaps in Sparkle's own localization tables before signing the framework.
for table in "$root/Resources/SparkleLocalizations/"*.lproj/Sparkle.strings; do
    locale="$(basename "$(dirname "$table")")"
    destination="$sparkle/Resources/$locale/Sparkle.strings"
    mkdir -p "$(dirname "$destination")"
    plutil -convert xml1 -o "$scratch/translations.plist" "$table"
    if [[ -f "$destination" ]]; then
        /usr/libexec/PlistBuddy -c "Merge \"$scratch/translations.plist\"" "$destination"
    else
        cp "$scratch/translations.plist" "$destination"
    fi
    plutil -convert binary1 "$destination"
done
# Sparkle's helpers must carry the same signing identity as the host.
for helper in "$sparkle"/XPCServices/*.xpc "$sparkle/Autoupdate" "$sparkle/Updater.app"; do
    codesign "${sign[@]}" --preserve-metadata=entitlements "$helper"
done
codesign "${sign[@]}" "$frameworks/Sparkle.framework"
for arch in arm64 x86_64; do
    xcrun swiftc -O -parse-as-library -sdk "$sdk" -target "$arch-apple-macos26.0" \
        -F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
        -module-cache-path "$scratch/Modules" "$root/Setup.swift" -o "$scratch/setup-$arch"
done
xcrun lipo -create "$scratch/setup-arm64" "$scratch/setup-x86_64" -output "$app/Contents/MacOS/CanopySetup"

codesign "${sign[@]}" --entitlements "$root/Extension.entitlements" "$extension"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
mkdir -p "$(dirname "$output")"
mv "$app" "$output"
printf 'Built %s\n' "$output"
