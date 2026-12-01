#!/bin/sh
set -eu

lsregister="${LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"

refreshed=0
for app in "$@"; do
    [ -f "$app/Contents/Info.plist" ] || continue
    touch "$app"
    case "$app" in
        /*) app_path="$app" ;;
        *) app_path="$PWD/$app" ;;
    esac
    "$lsregister" -f "$app_path"
    printf 'Refreshed icon registration for %s\n' "$app"
    refreshed=1
done

if [ "$refreshed" -eq 0 ]; then
    printf 'Build MacZestKit with make build or make dev first.\n' >&2
    exit 1
fi

dock_user=$(id -un)
if pgrep -u "$dock_user" -x Dock >/dev/null; then
    killall -u "$dock_user" Dock
fi
