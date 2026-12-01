#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

arch_only=0
update_cask=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch-only)
            arch_only=1
            ;;
        --update-cask)
            update_cask=1
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
    shift
done

version="$(tr -d '[:space:]' < VERSION)"
build_args=()
if (( ! arch_only )); then
    build_args+=(--universal)
fi

if [[ -z "${MACZESTKIT_SIGN_IDENTITY:-}" ]]; then
    ADHOC=1 ./build_app.sh "${build_args[@]}"
else
    ./build_app.sh "${build_args[@]}"
fi

volume_name="MacZestKit ${version}"
bg_image="resources/dmg-background.png"
if [[ ! -f "$bg_image" ]]; then
    swift scripts/dmg-bg.swift
fi

staging_dir="build/dmg-staging"
rw_dmg="build/MacZestKit-${version}-rw.dmg"
mount_device=""
cleanup() {
    if [[ -n "$mount_device" ]]; then
        hdiutil detach "$mount_device" >/dev/null 2>&1 || true
    fi
    rm -rf "$staging_dir" "$rw_dmg"
}
trap cleanup EXIT
rm -rf "$staging_dir" "$rw_dmg"
mkdir -p "$staging_dir/.background"

ditto "build/MacZestKit.app" "$staging_dir/MacZestKit.app"
ln -s /Applications "$staging_dir/Applications"
cp "$bg_image" "$staging_dir/.background/background.png"
cp "resources/MacZestKit.icns" "$staging_dir/.VolumeIcon.icns"

cat > "$staging_dir/How to Open.txt" <<'TXT'
MacZestKit Installation & First Launch Guide
============================================

1. Drag MacZestKit.app into the Applications folder.

2. Because this release is not notarized with an Apple Developer ID,
   macOS Gatekeeper may block the first launch when downloaded from the web.

   Option A (No Terminal):
   - Try opening MacZestKit from Applications once.
   - Open System Settings -> Privacy & Security -> click "Open Anyway".

   Option B (Terminal):
   - Run:
     xattr -cr /Applications/MacZestKit.app


วิธีติดตั้งและเปิดใช้งาน MacZestKit ครั้งแรก
======================================

1. ลาก MacZestKit.app ไปวางในโฟลเดอร์ Applications

2. หาก macOS แจ้งเตือน Gatekeeper ไม่ให้เปิดแอปในครั้งแรก:

   วิธีที่ 1 (ไม่ต้องใช้ Terminal):
   - กดเปิด MacZestKit จาก Applications 1 ครั้ง
   - ไปที่ System Settings -> Privacy & Security -> กด "Open Anyway"

   วิธีที่ 2 (ใช้ Terminal):
   - รันคำสั่ง:
     xattr -cr /Applications/MacZestKit.app
TXT

dmg_path="build/MacZestKit-${version}.dmg"
rm -f "$dmg_path" "${dmg_path}.sha256"

hdiutil create -volname "$volume_name" \
    -srcfolder "$staging_dir" \
    -ov -format UDRW -fs HFS+ \
    "$rw_dmg"

attach_output="$(hdiutil attach -readwrite -noverify -noautoopen "$rw_dmg")"
mount_line="$(print -r -- "$attach_output" | awk -F'\t' '/\/Volumes\// {print; exit}')"
mount_device="$(print -r -- "$mount_line" | awk -F'\t' '{print $1}' | xargs)"
mount_dir="$(print -r -- "$mount_line" | awk -F'\t' '{print $3}')"

if [[ -z "$mount_device" || -z "$mount_dir" ]]; then
    echo "Failed to mount read-write DMG." >&2
    exit 1
fi

if xcrun --find SetFile >/dev/null 2>&1; then
    xcrun SetFile -a C "$mount_dir"
fi

for hidden_entry in "$mount_dir/.background" "$mount_dir/.fseventsd" "$mount_dir/.VolumeIcon.icns"; do
    if [[ -e "$hidden_entry" ]]; then
        chflags hidden "$hidden_entry" 2>/dev/null || true
    fi
done

if ! osascript - "$volume_name" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            try
                set pathbar visible of container window to false
            end try
            try
                set sidebar width of container window to 0
            end try
            set the bounds of container window to {200, 120, 860, 628}
            set viewOptions to the icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 96
            set text size of viewOptions to 13
            set background picture of viewOptions to file ".background:background.png"
            set position of item "MacZestKit.app" of container window to {185, 248}
            set position of item "Applications" of container window to {475, 248}
            set position of item "How to Open.txt" of container window to {330, 390}
            try
                set position of item ".background" of container window to {140, 680}
            end try
            try
                set position of item ".fseventsd" of container window to {330, 680}
            end try
            try
                set position of item ".DS_Store" of container window to {520, 680}
            end try
            try
                set position of item ".VolumeIcon.icns" of container window to {680, 680}
            end try
            update without registering applications
            set the bounds of container window to {200, 120, 860, 628}
            delay 2
            close
        end tell
    end tell
end run
APPLESCRIPT
then
    echo "Warning: Could not apply Finder DMG layout via AppleScript; continuing without custom layout." >&2
fi

sync
if ! hdiutil detach "$mount_device" >/dev/null 2>&1; then
    sleep 1
    hdiutil detach "$mount_device" >/dev/null
fi
mount_device=""

hdiutil convert "$rw_dmg" -format UDZO -imagekey zlib-level=9 -o "$dmg_path"
rm -f "$rw_dmg"

if [[ "${MACZESTKIT_SIGN_IDENTITY:-}" == Developer\ ID\ Application:* ]]; then
    codesign --force --timestamp --sign "$MACZESTKIT_SIGN_IDENTITY" "$dmg_path"
    if [[ -n "${MACZESTKIT_NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$dmg_path" --keychain-profile "$MACZESTKIT_NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg_path"
    fi
fi

checksum="$(shasum -a 256 "$dmg_path" | awk '{print $1}')"
printf '%s  %s\n' "$checksum" "$(basename "$dmg_path")" > "${dmg_path}.sha256"

zip_path="build/MacZestKit-${version}.zip"
rm -f "$zip_path" "${zip_path}.sha256"
ditto -c -k --sequesterRsrc --keepParent "build/MacZestKit.app" "$zip_path"
zip_checksum="$(shasum -a 256 "$zip_path" | awk '{print $1}')"
printf '%s  %s\n' "$zip_checksum" "$(basename "$zip_path")" > "${zip_path}.sha256"

if (( update_cask )); then
    cask_file="Casks/maczestkit.rb"
    if [[ ! -f "$cask_file" ]]; then
        echo "Missing $cask_file" >&2
        exit 1
    fi
    VERSION="$version" CHECKSUM="$checksum" perl -i -pe '
        s/^(\s*version\s+)"[^"]*"/$1"$ENV{VERSION}"/;
        s/^(\s*sha256\s+).*$/$1"$ENV{CHECKSUM}"/;
    ' "$cask_file"
    echo "Updated $cask_file (version=$version, sha256=$checksum)"
fi

echo "Created $dmg_path"
echo "DMG SHA-256: $checksum"
echo "Created $zip_path"
echo "ZIP SHA-256: $zip_checksum"
