#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin || "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]]; then
    echo 'Vice City Screensaver requires macOS 26 or later.' >&2
    exit 1
fi
if ! xcodebuild -version >/dev/null 2>&1; then
    echo 'Install full Xcode, open it once, and select it as the active developer directory.' >&2
    exit 1
fi

root="$(cd "$(dirname "$0")" && pwd)"
applications="$HOME/Applications"
app="$applications/Vice City Screensaver.app"
# Match earlier builds by their installation path so the provider can be upgraded in place.
for previous_app in "$applications/Vice City Canopy.app" "$applications/Vice City Canopy Native.app"; do
    if [[ ! -e "$app" && -d "$previous_app" ]]; then app="$previous_app"; fi
done
if [[ -e "$app" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null)" != local.vicecity.canopy.native ]]; then
    printf 'A different app already exists at %s\n' "$app" >&2
    exit 1
fi

mkdir -p "$applications"
stage="$(mktemp -d "$applications/.vice-city-screensaver.XXXXXX")"
previous="$stage/Previous.app"
cleanup() {
    # Restore the previous application if registration failed during an upgrade.
    if [[ -d "$previous" && ! -e "$app" ]]; then
        mv "$previous" "$app"
        "$register" -f "$app" || true
        pluginkit -a "$app/$extension" || true
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
extension=Contents/Extensions/CanopyNative.appex
"$root/tools/build.sh" "$stage/New.app"

if [[ -d "$app" ]]; then mv "$app" "$previous"; fi
mv "$stage/New.app" "$app"
if ! "$register" -f "$app" || ! pluginkit -a "$app/$extension"; then
    mv "$app" "$stage/Failed.app"
    echo 'macOS could not register Vice City Screensaver.' >&2
    exit 1
fi
open "$app"
