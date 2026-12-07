#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-"$root/dist/Vice-City-Canopy.dmg"}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/vice-city-canopy-package.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

if [[ -e "$output" ]]; then
    printf 'Output already exists: %s\n' "$output" >&2
    exit 1
fi
"$root/tools/build.sh" "$scratch/Vice City Canopy.app"
ln -s /Applications "$scratch/Applications"
mkdir -p "$(dirname "$output")"
hdiutil create -quiet -volname 'Vice City Canopy' -srcfolder "$scratch" -format UDZO "$output"
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$output"
fi
printf 'Packaged %s\n' "$output"
