# Shared by launch.command and package.command from the project root.
snip_snap_send_version() {
    local value
    value="$(cat VERSION)"
    if [[ ! "$value" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "VERSION must contain three numbers, for example 0.1.0." >&2
        return 1
    fi
    echo "$value"
}

require_mac_tools() {
    local system_version
    if [[ "$(uname -s)" != Darwin ]]; then
        echo "Snip Snap Send requires a Mac running macOS 14 or later." >&2
        return 1
    fi
    system_version="$(sw_vers -productVersion)"
    if (( ${system_version%%.*} < 14 )); then
        echo "Snip Snap Send requires macOS 14 or later. This Mac runs $system_version." >&2
        return 1
    fi
    if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
        echo "Install Xcode 15.1 or newer, or run xcode-select --install for the Command Line Tools, then try again." >&2
        return 1
    fi
}

verify_snip_snap_send() {
    local bundle="$1" mode="$2" version="$3"
    local binary="$bundle/Contents/MacOS/SnipSnapSend" info="$bundle/Contents/Info.plist"
    local framework="$bundle/Contents/Frameworks/Sparkle.framework"
    test -x "$binary"
    test -s "$bundle/Contents/Resources/SnipSnapSend.icns"
    cmp LICENSE "$bundle/Contents/Resources/LICENSE.txt"
    cmp THIRDPARTY.md "$bundle/Contents/Resources/THIRDPARTY.md"
    test -s "$bundle/Contents/Resources/Sparkle-LICENSE.txt"
    test -x "$framework/Sparkle"
    xcrun lipo "$framework/Sparkle" -verify_arch arm64 x86_64
    test "$(plutil -extract CFBundleIdentifier raw "$info")" = ph.devlin.SnipSnapSend
    test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
    test "$(plutil -extract CFBundleVersion raw "$info")" = "$version"
    if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
        test "$(plutil -extract SUPublicEDKey raw "$info")" = "$SPARKLE_PUBLIC_KEY"
        test "$(plutil -extract SUFeedURL raw "$info")" = \
            "https://github.com/iamdevlinph/snip-snap-send/releases/latest/download/appcast.xml"
    else
        test "$(plutil -extract SUEnableAutomaticChecks raw "$info")" = false
        test "$(plutil -extract SUAutomaticallyUpdate raw "$info")" = false
    fi
    if [[ "$mode" == universal ]]; then
        xcrun lipo "$binary" -verify_arch arm64 x86_64
    fi
    codesign --verify --deep --strict --all-architectures "$bundle"
}

build_snip_snap_send() {
    local bundle="$1" mode="$2" version="$3"
    local binary="$bundle/Contents/MacOS/SnipSnapSend" info="$bundle/Contents/Info.plist"
    local scratch arch bin_dir sparkle framework tools
    scratch="$(dirname "$bundle")"
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$bundle/Contents/Frameworks"
    sed "s/@@VERSION@@/$version/g" Support/Info.plist > "$info"
    if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
        [[ "$SPARKLE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || {
            echo "Invalid SPARKLE_PUBLIC_KEY." >&2
            return 1
        }
        plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$info"
    else
        # Development builds must never attempt to fetch or install an update.
        plutil -remove SUFeedURL "$info"
        plutil -replace SUEnableAutomaticChecks -bool false "$info"
        plutil -replace SUAutomaticallyUpdate -bool false "$info"
    fi
    plutil -lint "$info"
    install -m 644 Support/SnipSnapSend.icns "$bundle/Contents/Resources/SnipSnapSend.icns"
    install -m 644 LICENSE "$bundle/Contents/Resources/LICENSE.txt"
    install -m 644 THIRDPARTY.md "$bundle/Contents/Resources/THIRDPARTY.md"

    if [[ "$mode" == universal ]]; then
        for arch in arm64 x86_64; do
            xcrun swift build -c release --arch "$arch" --product SnipSnapSend
            bin_dir="$(xcrun swift build -c release --arch "$arch" --show-bin-path)"
            cp "$bin_dir/SnipSnapSend" "$scratch/$arch"
        done
        xcrun lipo -create "$scratch/arm64" "$scratch/x86_64" -output "$binary"
        chmod 755 "$binary"
    else
        xcrun swift build -c release --product SnipSnapSend
        bin_dir="$(xcrun swift build -c release --show-bin-path)"
        install -m 755 "$bin_dir/SnipSnapSend" "$binary"
    fi
    # Copy the full upstream framework, retaining its signed XPC services,
    # updater and symlinks. Sign the outer bundle only after embedding it.
    sparkle="$(find "$PWD/.build/artifacts" -type d -name Sparkle.xcframework -print)"
    test -d "$sparkle"
    framework="$(find "$sparkle" -type d -name Sparkle.framework -print)"
    test -d "$framework"
    ditto "$framework" "$bundle/Contents/Frameworks/Sparkle.framework"
    install -m 644 "$(dirname "$sparkle")/LICENSE" "$bundle/Contents/Resources/Sparkle-LICENSE.txt"
    if [[ -n "${GITHUB_ENV:-}" ]]; then
        tools="$(dirname "$sparkle")/bin"
        test -x "$tools/generate_appcast"
        test -x "$tools/sign_update"
        echo "SPARKLE_BIN=$tools" >> "$GITHUB_ENV"
    fi
    codesign --force --sign - --timestamp=none "$bundle"
    verify_snip_snap_send "$bundle" "$mode" "$version"
}
