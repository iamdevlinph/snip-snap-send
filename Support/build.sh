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
    test -x "$binary"
    test -s "$bundle/Contents/Resources/SnipSnapSend.icns"
    test "$(plutil -extract CFBundleIdentifier raw "$info")" = ph.devlin.SnipSnapSend
    test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
    test "$(plutil -extract CFBundleVersion raw "$info")" = "$version"
    if [[ "$mode" == universal ]]; then
        xcrun lipo "$binary" -verify_arch arm64 x86_64
    fi
    codesign --verify --strict --all-architectures "$bundle"
}

build_snip_snap_send() {
    local bundle="$1" mode="$2" version="$3"
    local binary="$bundle/Contents/MacOS/SnipSnapSend" info="$bundle/Contents/Info.plist"
    local scratch arch bin_dir
    scratch="$(dirname "$bundle")"
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
    sed "s/@@VERSION@@/$version/g" Support/Info.plist > "$info"
    plutil -lint "$info"
    install -m 644 Support/SnipSnapSend.icns "$bundle/Contents/Resources/SnipSnapSend.icns"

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
    codesign --force --sign - --timestamp=none "$bundle"
    verify_snip_snap_send "$bundle" "$mode" "$version"
}
