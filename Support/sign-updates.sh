#!/bin/bash
set +x
set -euo pipefail
umask 077

# Restrict the signing seed to this shell and the Sparkle tools' standard input.
seed=${SPARKLE_PRIVATE_KEY:?Missing Sparkle signing secret}
unset SPARKLE_PRIVATE_KEY
: "${SPARKLE_PUBLIC_KEY:?Missing Sparkle public key}" "${SPARKLE_BIN:?Missing Sparkle tools}"
if ! [[ $seed =~ ^[A-Za-z0-9+/]{43}=$ && $SPARKLE_PUBLIC_KEY =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
    echo "Expected a base64-encoded 32-byte seed exported by generate_keys." >&2
    exit 1
fi

cd "$(dirname "$0")/.."
source Support/build.sh
version="$(snip_snap_send_version)"
[[ "${GITHUB_REPOSITORY:-iamdevlinph/snip-snap-send}" == iamdevlinph/snip-snap-send ]] || exit 1
archive="SnipSnapSend-$version.zip"
releases="https://github.com/iamdevlinph/snip-snap-send/releases"
stage=$(mktemp -d "$PWD/dist/sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

# A fresh directory excludes DMGs, previous versions and existing appcasts.
cp "dist/$archive" "$stage/"
cp RELEASE_NOTES.md "$stage/${archive%.zip}.md"
feed="$stage/appcast.xml"
printf '%s\n' "$seed" | "$SPARKLE_BIN/generate_appcast" --ed-key-file - \
    --download-url-prefix "$releases/download/v$version/" --maximum-deltas 0 \
    --embed-release-notes -o "$feed" "$stage"
printf '%s\n' "$seed" | "$SPARKLE_BIN/sign_update" --ed-key-file - --verify "$feed"

# A mismatched signing key can produce a warning and an unsigned enclosure.
# Check the actual bundle and require a signature for the exact ZIP we publish.
signature=$(python3 - "$feed" "dist/$archive" "$version" "$releases" <<'PY'
import os, plistlib, sys, zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

feed, archive, version, releases = sys.argv[1:]
archive = Path(archive)
with zipfile.ZipFile(archive) as package:
    app = plistlib.loads(package.read("Snip Snap Send.app/Contents/Info.plist"))

def require(ok, message):
    if not ok:
        raise SystemExit(message)

require(app.get("CFBundleIdentifier") == "ph.devlin.SnipSnapSend", "Wrong app in ZIP")
require(app.get("CFBundleVersion") == app.get("CFBundleShortVersionString") == version, "Wrong app version")
require(app.get("SUPublicEDKey") == os.environ["SPARKLE_PUBLIC_KEY"], "Wrong public key in app")
require(app.get("SUFeedURL") == f"{releases}/latest/download/appcast.xml", "Wrong feed URL in app")
for flag in ("SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
    require(app.get(flag) is True, f"Missing or disabled {flag} in app")
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel, = ET.parse(feed).findall("channel")
require(channel.findtext(ns + "bundleIdentifier") == app["CFBundleIdentifier"], "Wrong bundle identifier")
item, = channel.findall("item")
require(item.findtext(ns + "version") == item.findtext(ns + "shortVersionString") == version,
        "Wrong version in appcast")
notes = Path("RELEASE_NOTES.md").read_text(encoding="utf-8").strip()
require(notes and item.findtext("description", "").strip() == notes, "Missing or incorrect release notes")
enclosure, = item.findall(".//enclosure")
require(enclosure.get("url") == f"{releases}/download/v{version}/{archive.name}", "Wrong ZIP URL")
require(enclosure.get("length") == str(archive.stat().st_size), "Wrong ZIP length")
signature = enclosure.get(ns + "edSignature")
require(signature, "Unsigned ZIP. Check the Sparkle signing key against the app's public key.")
print(signature)
PY
)
printf '%s\n' "$seed" | "$SPARKLE_BIN/sign_update" --ed-key-file - --verify "dist/$archive" "$signature"
mv -f "$feed" dist/appcast.xml
echo "Verified Sparkle signatures for appcast.xml and $archive."
