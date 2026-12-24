#!/bin/zsh
# Builds Verso.app into build/. "./build.sh install" also puts it in ~/Applications and starts it.
set -euo pipefail
cd "${0:A:h}"

# Uses Xcode's tools even when xcode-select points somewhere else.
if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode.app ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi

swift build -c release --product Verso
swift build -c release --product verso-cli
bin=$(swift build -c release --show-bin-path)

app=build/Verso.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$bin/Verso" "$app/Contents/MacOS/Verso"
cp "$bin/verso-cli" "$app/Contents/Helpers/verso"
strip -x "$app/Contents/MacOS/Verso" "$app/Contents/Helpers/verso"
cp Support/Info.plist "$app/Contents/Info.plist"
[[ -f Support/AppIcon.icns ]] && cp Support/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
ditto Support/Characters "$app/Contents/Resources/Characters"

# Signed for this Mac only. macOS ties microphone and notification permission to the signature, and without the fixed
# requirement below it would treat every rebuild as a new app and ask again.
codesign --force --sign - --identifier local.verso.command "$app/Contents/Helpers/verso"
codesign --force --sign - --identifier local.verso -r='designated => identifier "local.verso"' "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app ($(du -sh "$app" | cut -f1 | tr -d ' '))"

if [[ ${1:-} == install ]]; then
    target=~/Applications/Verso.app
    # Asks a running copy to quit, so that what is being typed is saved, and waits until it has.
    if pkill -TERM -x Verso; then for _ in {1..50}; do pgrep -x Verso >/dev/null || break; sleep 0.1; done; fi
    mkdir -p ~/Applications
    rm -rf "$target"
    ditto "$app" "$target"
    # With "Start at login" on, macOS brings Verso back after a crash, but only if macOS has started it.
    launchctl kickstart "gui/$UID/local.verso" 2>/dev/null || open "$target"
    echo "Installed $target"
fi
