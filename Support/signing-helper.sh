#!/bin/bash
# Run on a disposable macOS release runner, between packaging and Sparkle signing.
# The packager removes its staging app. Sign a fresh copy from its verified ZIP.
set +x
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }
[[ $# == 3 ]] || fail "Usage: $0 <App Name.app> <package.zip> <package.dmg>"
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == macOS && ${GITHUB_REF:-} == refs/heads/main ]] ||
    fail "Developer ID signing requires the macOS release job on main."
[[ "$1" == *.app && "$2" == *.zip && "$3" == *.dmg && -s "$2" && -s "$3" ]] ||
    fail "Expected the packaged app name, ZIP and DMG."
for key in APPLE_CERTIFICATE_BASE64 APPLE_CERTIFICATE_PASSWORD APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
    [[ -n ${!key:-} ]] || fail "Missing $key in the macos-release environment."
    export -n "$key"
done
[[ $APPLE_TEAM_ID =~ ^[A-Z0-9]{10}$ ]] || fail "Invalid Apple Team ID."

stage=$(mktemp -d "${RUNNER_TEMP:?}/developer-id.XXXXXXXX")
keychain="$stage/release.keychain-db"
mountpoint="$stage/mounted"
mounted=0
# codesign resolves identities through the user search list even if the key
# was successfully imported and visible to a keychain-specific lookup.
original=()
while IFS= read -r path; do
    [[ -z $path ]] || original+=("$path")
done < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"//;s/"[[:space:]]*$//')
(( ${#original[@]} > 0 )) || fail "Could not read the runner's keychain search list."
cleanup() {
    local result=$?
    trap - EXIT
    set +e
    if [[ -f "$keychain" ]]; then
        security list-keychains -d user -s "${original[@]}" || result=1
        security delete-keychain "$keychain" || result=1
    fi
    if (( mounted )); then
        hdiutil detach "$mountpoint" || hdiutil detach -force "$mountpoint" || exit 1
    fi
    rm -rf "$stage" || result=1
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

name=${1##*/}
app="$stage/input/$name"
zip="$stage/${2##*/}"
dmg="$stage/${3##*/}"
ditto -x -k "$2" "$stage/input"
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
binary="Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$info")"
[[ "$2" == *-"$version".zip && "${2%.zip}" == "${3%.dmg}" && -x "$app/$binary" ]] ||
    fail "Bundle and release filenames disagree."
echo "Checking the packaged app before signing."
codesign --verify --deep --strict --all-architectures "$app"

echo "Creating a temporary signing keychain."
keychain_password=$(openssl rand -hex 32)
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security list-keychains -d user -s "$keychain" "${original[@]}"
echo "Importing the Developer ID identity."
printf '%s' "$APPLE_CERTIFICATE_BASE64" | base64 -D > "$stage/signing.p12"
security import "$stage/signing.p12" -k "$keychain" -f pkcs12 -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
rm -f "$stage/signing.p12"
unset APPLE_CERTIFICATE_BASE64 APPLE_CERTIFICATE_PASSWORD
echo "Configuring private key access for codesign."
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
unset keychain_password
identity=$(security find-identity -v -p codesigning "$keychain" |
    awk -v team="($APPLE_TEAM_ID)\"" '/"Developer ID Application: / && $NF == team {print $2}')
[[ $identity =~ ^[A-Fa-f0-9]{40}$ ]] || fail "Expected one valid Developer ID Application identity for this team."
security find-identity -v -p codesigning | awk -v id="$identity" '$2 == id {found=1} END {exit !found}' ||
    fail "The imported Developer ID identity is missing from the runner's keychain search list."

sign() {
    echo "Signing ${!#}."
    codesign --force --timestamp --sign "$identity" "$@"
}

verify_signature() {
    local details
    codesign --verify --strict --all-architectures "$1"
    details=$(codesign --display --verbose=4 "$1" 2>&1)
    [[ "$details" == *"Authority=Developer ID Application: "* &&
       "$details" == *"TeamIdentifier=$APPLE_TEAM_ID"* && "$details" == *"Timestamp="* ]] ||
        fail "Unexpected Developer ID signature or missing secure timestamp on ${1##*/}."
}

notarize() {
    local id status
    # The runner is disposable. Avoid a second keychain lookup for notarization.
    local auth=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
    echo "Sending ${1##*/} to Apple."
    id=$(xcrun notarytool submit "$1" "${auth[@]}" --output-format json | plutil -extract id raw -)
    echo "Submitted ${1##*/} for notarization ($id)."
    # Keep the ID even for a slow submission. Require explicit acceptance.
    xcrun notarytool wait "$id" "${auth[@]}" --timeout 2h --no-progress ||
        echo "Checking final status of $id."
    status=$(xcrun notarytool info "$id" "${auth[@]}" --output-format json | plutil -extract status raw -)
    if [[ "$status" != Accepted ]]; then
        if [[ "$status" == Invalid || "$status" == Rejected ]]; then
            xcrun notarytool log "$id" "${auth[@]}" | plutil -extract issues json -o - - >&2 || true
        fi
        fail "Notarization $id returned '$status'. No release was published."
    fi
    # Allow for ticket propagation before failing the release.
    xcrun stapler staple "$2" || { sleep 20; xcrun stapler staple "$2"; }
    xcrun stapler validate "$2"
}

verify_app() {
    verify_signature "$1"
    codesign --verify --deep --strict --all-architectures "$1"
    cmp "$app/$binary" "$1/$binary"
    cmp "$info" "$1/Contents/Info.plist"
    xcrun stapler validate "$1"
    spctl --assess --type execute --verbose "$1"
}

# Sparkle 2's manual signing order. Only its Downloader keeps entitlements.
framework="$app/Contents/Frameworks/Sparkle.framework"
sparkle="$framework/Versions/B"
sign --options runtime "$sparkle/XPCServices/Installer.xpc"
sign --options runtime --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
sign --options runtime "$sparkle/Autoupdate"
sign --options runtime "$sparkle/Updater.app"
sign --options runtime "$framework"
sign --options runtime "$app"
verify_signature "$app"
codesign --verify --deep --strict --all-architectures "$app"

# ZIP files cannot be stapled. Recreate the Sparkle archive from the stapled app.
ditto -c -k --keepParent "$app" "$stage/submission.zip"
notarize "$stage/submission.zip" "$app"
ditto -c -k --keepParent "$app" "$zip"
ditto -x -k "$zip" "$stage/extracted"
verify_app "$stage/extracted/$name"

mkdir "$stage/payload" "$mountpoint" "$stage/installed"
ditto "$app" "$stage/payload/$name"
ln -s /Applications "$stage/payload/Applications"
hdiutil create -volname "${name%.app}" -fs HFS+ -format UDZO -srcfolder "$stage/payload" "$dmg"
sign --identifier "$(plutil -extract CFBundleIdentifier raw "$info").dmg" "$dmg"
notarize "$dmg" "$dmg"
verify_signature "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
hdiutil verify "$dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$mountpoint" "$dmg"
mounted=1
[[ $(readlink "$mountpoint/Applications") == /Applications ]] || fail "Missing Applications link."
ditto "$mountpoint/$name" "$stage/installed/$name"
hdiutil detach "$mountpoint"
mounted=0
verify_app "$stage/installed/$name"

mv -f "$zip" "$2"
mv -f "$dmg" "$3"
shasum -a 256 "$2" "$3"
