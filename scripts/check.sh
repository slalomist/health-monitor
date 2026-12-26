#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$(/bin/bash "$root/scripts/build.sh" "${1:-$root/build}")"
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/HealthMonitor"

/bin/bash -n "$root/scripts/build.sh" "$root/scripts/check.sh"
/usr/bin/plutil -lint "$plist"
[[ "$(/usr/bin/plutil -extract LSUIElement raw "$plist")" == true ]]
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist")" == local.aleksandr.health-monitor ]]
[[ -x "$binary" ]]

# File Provider may attach FinderInfo at any time, including between two checks.
# Recheck the delivered signature and bundle contents on a clean local copy.
clean="$(mktemp -d "${TMPDIR:-/tmp}/health-monitor-check.XXXXXX")"
trap 'rm -rf "$clean"' EXIT
/usr/bin/ditto --noextattr --norsrc "$app" "$clean/Health Monitor.app"
/usr/bin/codesign --verify --strict --verbose=2 "$clean/Health Monitor.app"
"$binary" --self-check
"$binary" --diagnose
