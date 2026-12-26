#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-$root/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"

lock="$output/.health-monitor-build-lock"
if ! mkdir "$lock"; then
    echo "Другая сборка использует $output." >&2
    exit 1
fi
stage=""
cleanup() {
    if [[ -n "$stage" ]]; then rm -rf "$stage"; fi
    rmdir "$lock"
}
trap cleanup EXIT

stage="$(mktemp -d "${TMPDIR:-/tmp}/health-monitor-build.XXXXXX")"
app="$stage/Health Monitor.app"
destination="$output/Health Monitor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ru.lproj"

cp -X "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp -X "$root/Resources/Localizable.ru.strings" "$app/Contents/Resources/ru.lproj/Localizable.strings"
/usr/bin/xcrun swiftc -swift-version 6 -O -target arm64-apple-macosx14.0 \
    -module-cache-path "$output/.module-cache" \
    -o "$app/Contents/MacOS/HealthMonitor" "$root"/Sources/*.swift
/usr/bin/xattr -cr "$app"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict "$app"

if [[ -e "$destination" ]]; then
    mv "$destination" "$stage/previous"
fi
if ! mv "$app" "$destination"; then
    if [[ -e "$stage/previous" ]] && ! mv "$stage/previous" "$destination"; then
        echo "Предыдущая сборка сохранена в $stage/previous." >&2
        stage=""
    fi
    exit 1
fi
printf '%s\n' "$destination"
