#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-"$root/dist/Vice-City-Screensaver.dmg"}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/vice-city-screensaver-package.XXXXXX")"
mountpoint="$scratch/volume"
mounted=false
trap 'if "$mounted"; then hdiutil detach -quiet "$mountpoint" || exit 1; fi; rm -rf "$scratch"' EXIT

if [[ -e "$output" ]]; then
    printf 'Output already exists: %s\n' "$output" >&2
    exit 1
fi
mkdir "$scratch/contents" "$mountpoint"
"$root/tools/build.sh" "$scratch/contents/Vice City Screensaver.app"
ln -s /Applications "$scratch/contents/Applications"
cp "$root/Resources/Disk.icns" "$scratch/contents/.VolumeIcon.icns"
mkdir -p "$(dirname "$output")"
hdiutil create -quiet -volname 'Vice City Screensaver' -srcfolder "$scratch/contents" -format UDRW "$scratch/writable.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mountpoint" "$scratch/writable.dmg"
mounted=true
# hdiutil does not copy the staging folder's custom-icon flag onto the volume root.
xcrun SetFile -a C "$mountpoint"
hdiutil detach -quiet "$mountpoint"
mounted=false
hdiutil convert -quiet "$scratch/writable.dmg" -format UDZO -o "$output"
# Finder stores the file icon separately from the volume icon inside the image.
xcrun swift -e '
import AppKit
guard let icon = NSImage(contentsOfFile: CommandLine.arguments[1]),
      NSWorkspace.shared.setIcon(icon, forFile: CommandLine.arguments[2], options: []) else { exit(1) }
' "$root/Resources/Disk.icns" "$output"
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" \
        --identifier local.vicecity.canopy.diskimage "$output"
fi
printf 'Packaged %s\n' "$output"
