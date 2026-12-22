#!/bin/bash
set -euo pipefail

usage() {
    echo "Usage: bash launch.command [--build-only]"
}

if [[ $# -gt 1 ]]; then usage >&2; exit 2; fi
case "${1:-}" in
    ""|--build-only) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

cd "$(dirname "$0")"
source Support/build.sh
require_mac_tools
version="$(snip_snap_send_version)"
echo "Building Snip Snap Send ${version}..."

# Stage and verify a complete bundle before replacing a previous local build.
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.pack.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Snip Snap Send.app"
app="$PWD/dist/Snip Snap Send.app"
build_snip_snap_send "$bundle" host "$version"

if [[ -e "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    if [[ -e "$stage/previous.app" ]]; then
        trap - EXIT
        mv "$stage/previous.app" "$app"
    fi
    exit 1
fi
echo "Built $app"
if [[ "${1:-}" != --build-only ]]; then
    open "$app"
fi
