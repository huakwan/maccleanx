#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"
executable="MacZestKit"
display_name="MacZestKit"
bundle_id="com.huakwan.maczestkit"
build_flags=(-O)
dev_plist=""
if [[ "${1:-}" == "--dev" ]]; then
    executable="MacZestKitDev"
    display_name="MacZestKit Dev"
    bundle_id="com.huakwan.maczestkit.dev"
    build_flags=(-D DEBUG -D MACZESTKIT_DEV -Onone -g)
    shift
fi

bundle="build/$executable.app"
version="$(tr -d '[:space:]' < VERSION)"
architecture="$(uname -m)"
plist="$bundle/Contents/Info.plist"
binary="$bundle/Contents/MacOS/$executable"
icon_name="MacZestKit.icns"
icon_source="resources/$icon_name"
menu_bar_icon_name="MacZestKitMenuBar.png"
menu_bar_icon_source="resources/$menu_bar_icon_name"
bundle_resources="$bundle/Contents/Resources"
swift_sources=(src/**/*.swift)

if [[ "$executable" == "MacZestKitDev" ]]; then
    # Keep the ad-hoc signature intact when only reloadable code has changed.
    host_sources=(src/app/MacZestKitApp.swift src/app/HotReloadController.swift
        src/app/ReloadableContent.swift build_app.sh Makefile VERSION)
    source_digest() {
        shasum -a 256 "$@" | shasum -a 256 | cut -d ' ' -f 1
    }
    host_digest="$(source_digest "${host_sources[@]}")"
    if [[ -x "$binary" && -f "$plist" ]] &&
        [[ "$(plutil -extract MacZestKitDevHostDigest raw "$plist" 2>/dev/null)" == "$host_digest" ]] &&
        cmp -s "$icon_source" "$bundle_resources/$icon_name" &&
        cmp -s "$menu_bar_icon_source" "$bundle_resources/$menu_bar_icon_name" &&
        lipo -verify_arch "$architecture" "$binary" &&
        codesign --verify --strict "$bundle"; then
        echo "Reusing $bundle"
        if [[ "${1:-}" == "--run" ]]; then
            open "$bundle"
        fi
        exit 0
    fi

    # Match the file order and checksum format used by HotReloadController.
    reloadable_sources=()
    for source in "${swift_sources[@]}"; do
        case "$source" in
            src/app/MacZestKitApp.swift|src/app/HotReloadController.swift) ;;
            *) reloadable_sources+=("$source") ;;
        esac
    done
    source_checksum="$(source_digest "${reloadable_sources[@]}")"
    dev_plist="
    <key>MacZestKitDevHostDigest</key><string>$host_digest</string>
    <key>MacZestKitDevSourceDigest</key><string>$source_checksum</string>"
fi

mkdir -p "$bundle/Contents/MacOS" "$bundle_resources" build/module-cache

xcrun --sdk macosx swiftc -module-cache-path "$PWD/build/module-cache" \
    -target "${architecture}-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)" \
    "${build_flags[@]}" "${swift_sources[@]}" -o "$binary"

cp "$icon_source" "$menu_bar_icon_source" "$bundle_resources/"

cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$executable</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleName</key><string>$display_name</string>
    <key>CFBundleDisplayName</key><string>$display_name</string>
    <key>CFBundleIconFile</key><string>$icon_name</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
$dev_plist
</dict>
</plist>
PLIST

sign_identity="-"
if [[ "${ADHOC:-0}" != "1" ]]; then
    if [[ -n "${MACZESTKIT_SIGN_IDENTITY:-}" ]]; then
        sign_identity="$MACZESTKIT_SIGN_IDENTITY"
    else
        identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
        if print -r -- "$identities" | grep -q '"MacZestKit Local Signing"'; then
            sign_identity="MacZestKit Local Signing"
        elif print -r -- "$identities" | grep -q '"Huakwan Dev Signing"'; then
            sign_identity="Huakwan Dev Signing"
        fi
    fi
fi

codesign --force --sign "$sign_identity" "$bundle"
if [[ "$sign_identity" == "-" ]]; then
    echo "Built $bundle (ad-hoc signed; run scripts/setup-signing.sh once so Full Disk Access persists across rebuilds)"
else
    echo "Signed $bundle with '$sign_identity' (Full Disk Access persists across rebuilds)"
fi
if ! sh ./scripts/refresh-app-icon.sh "$bundle"; then
    printf 'Could not refresh the icon cache for %s.\n' "$bundle" >&2
fi
if [[ "${1:-}" == "--run" ]]; then
    open "$bundle"
fi
