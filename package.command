#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Support/build.sh

require_mac_tools
version="$(snip_snap_send_version)"
echo "Packaging Snip Snap Send $version for Apple silicon and Intel…"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.package.XXXXXX")"
mount="$stage/mounted"
mounted=0
cleanup_package() {
    if [[ "$mounted" == 1 ]]; then
        hdiutil detach "$mount" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup_package EXIT

bundle="$stage/Snip Snap Send.app"
archive="SnipSnapSend-$version.zip"
image="SnipSnapSend-$version.dmg"
build_snip_snap_send "$bundle" universal "$version"

# Extract and inspect the delivered archive, including the executable mode.
ditto -c -k --keepParent "$bundle" "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/unpacked"
verify_snip_snap_send "$stage/unpacked/Snip Snap Send.app" universal "$version"

# Finder installation only requires the signed app and an Applications link.
mkdir "$stage/payload" "$mount" "$stage/Applications"
ditto "$bundle" "$stage/payload/Snip Snap Send.app"
ln -s /Applications "$stage/payload/Applications"
hdiutil create -volname "Snip Snap Send" -fs HFS+ -format UDZO \
    -srcfolder "$stage/payload" "$stage/$image"
hdiutil verify "$stage/$image"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$stage/$image"
mounted=1
test "$(readlink "$mount/Applications")" = /Applications
verify_snip_snap_send "$mount/Snip Snap Send.app" universal "$version"

# Check a copy after ejecting the image. Leave the user's Applications untouched.
installed="$stage/Applications/Snip Snap Send.app"
ditto "$mount/Snip Snap Send.app" "$installed"
hdiutil detach "$mount"
mounted=0
verify_snip_snap_send "$installed" universal "$version"
cmp "$installed/Contents/MacOS/SnipSnapSend" "$stage/unpacked/Snip Snap Send.app/Contents/MacOS/SnipSnapSend"
mv "$stage/$image" "$stage/$archive" dist/
echo "Verified the DMG, Applications link, installed copy and ZIP."
shasum -a 256 "dist/$image" "dist/$archive"
