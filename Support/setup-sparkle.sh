#!/bin/bash
# Run once on the maintainer's Mac. Never print the private key or pass it as an argument.
set +x
set -euo pipefail
umask 077
repo=iamdevlinph/snip-snap-send
account=ph.devlin.SnipSnapSend
[[ $(uname -s) == Darwin ]] || { echo "Run on a Mac with a login Keychain." >&2; exit 1; }
[[ $(gh api user --jq .login) == iamdevlinph ]] || { echo "Sign in to GitHub CLI as the project owner." >&2; exit 1; }
existing=$(gh variable list --repo "$repo" --limit 1000 --json name,value --jq '.[] | select(.name == "SPARKLE_PUBLIC_KEY") | .value')
names=$(gh secret list --repo "$repo" --limit 1000 --json name --jq '.[].name')
if grep -Fxq SPARKLE_PRIVATE_KEY <<< "$names"; then
    [[ -n "$existing" ]] || { echo "Existing secret has no public key. Check repository settings." >&2; exit 1; }
    echo "Sparkle is already configured. No keys changed."
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
url=https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip
checksum=f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15
curl -fsSL --retry 3 "$url" -o "$tmp/sparkle.zip"
(cd "$tmp" && echo "$checksum  sparkle.zip" | shasum -a 256 -c -)
ditto -x -k "$tmp/sparkle.zip" "$tmp/tools"
keys="$tmp/tools/bin/generate_keys"
if [[ -z "$existing" ]]; then
    "$keys" --account "$account"
fi
public=$("$keys" --account "$account" -p)
[[ "$public" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid public key." >&2; exit 1; }
if [[ -n "$existing" && "$existing" != "$public" ]]; then
    echo "The existing public key does not match this Mac. Restore the original key first." >&2
    exit 1
fi
"$keys" --account "$account" -x "$tmp/key"
test -s "$tmp/key"
if [[ -z "$existing" ]]; then
    gh variable set SPARKLE_PUBLIC_KEY --repo "$repo" --body "$public"
fi
gh secret set SPARKLE_PRIVATE_KEY --repo "$repo" < "$tmp/key"
echo "Sparkle is configured. Keep an encrypted backup of the Snip Snap Send signing key from your login Keychain."
