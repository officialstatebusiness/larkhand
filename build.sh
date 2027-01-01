#!/bin/bash
# Larkhand build script.
#   ./build.sh            build the app into ./build/Larkhand.app
#   ./build.sh test       run the unit tests
#   ./build.sh install    build, copy to ~/Applications, and open it
#   ./build.sh flows      build, then run the core flows for real through the command-line test mode
#
# Signing: macOS remembers permissions (Microphone, Accessibility…) per code signature.
# A stable signing identity means you grant them once, not after every rebuild.
# Set LARKHAND_SIGN_IDENTITY to choose one; otherwise the first valid identity in your keychain is used,
# and if there is none the app is signed ad hoc (works, but permissions must be re-granted after rebuilds).
set -euo pipefail
cd "$(dirname "$0")"

DD=.build/dd
PRODUCT="$DD/Build/Products/Release/Larkhand.app"

build() {
    xcodebuild -project Larkhand.xcodeproj -scheme Larkhand -configuration Release \
        -derivedDataPath "$DD" build -quiet
    local identity="${LARKHAND_SIGN_IDENTITY:-}"
    if [ -z "$identity" ]; then
        identity="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/"/{print $2; exit}')"
    fi
    [ -z "$identity" ] && identity="-"
    ditto Web "$PRODUCT/Contents/Resources/web"
    codesign --force --options runtime --timestamp=none \
        --entitlements Config/Larkhand.entitlements --sign "$identity" "$PRODUCT"
    mkdir -p build
    rm -rf build/Larkhand.app
    ditto "$PRODUCT" build/Larkhand.app
    echo "Built build/Larkhand.app (signed with: $identity)"
}

case "${1:-build}" in
    build) build ;;
    test)
        xcodebuild -project Larkhand.xcodeproj -scheme Larkhand -configuration Debug \
            -derivedDataPath "$DD" test -quiet && echo "All tests passed." ;;
    install)
        build
        mkdir -p "$HOME/Applications"
        pkill -x Larkhand 2>/dev/null || true
        [ -d "$HOME/Applications/Larkhand.app" ] && mv "$HOME/Applications/Larkhand.app" "$HOME/.Trash/Larkhand $(date +%Y-%m-%d-%H%M%S).app"
        ditto build/Larkhand.app "$HOME/Applications/Larkhand.app"
        open "$HOME/Applications/Larkhand.app"
        echo "Installed to ~/Applications/Larkhand.app" ;;
    flows)
        build
        BIN=build/Larkhand.app/Contents/MacOS/Larkhand
        SCRATCH="$(mktemp -d)"
        "$BIN" --run "open TextEdit" \
               --run "switch to Finder" \
               --run "what's the volume" \
               --run "set volume to 30" \
               --run "what's the volume" \
               --run "create a folder called Larkhand Flow Test in $SCRATCH" \
               --run "go to example dot com" \
               --run "search for larkhand voice test" --yes
        echo "(Scratch folder: $SCRATCH)" ;;
    *) echo "Usage: ./build.sh [build|test|install|flows]"; exit 1 ;;
esac
