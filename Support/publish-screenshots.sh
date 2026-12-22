#!/bin/bash
set -euo pipefail
images=(Editor.png Combine.png Result.png Hotkeys.png)
previews="$RUNNER_TEMP/previews"

# Render and check generated demo content in a separate step without a token.
if [[ "${1:-}" == --render ]]; then
    test "$#" -eq 2
    python3 - "$2" "$previews" "${images[@]}" <<'PYTHON'
import hashlib
import json
import os
import struct
import subprocess
import sys
from pathlib import Path

bundle, directory, *names = sys.argv[1:]
executable = Path(bundle) / "Contents/MacOS/SnipSnapSend"
output = Path(directory)
output.mkdir(parents=True, exist_ok=True)
subprocess.run([str(executable), "--sample-previews", str(output)], timeout=60, check=True)
shortcuts = json.loads((output / "Shortcuts.json").read_text(encoding="utf-8"))
if len(shortcuts["global"]) != 9 or not shortcuts["copyColor"]:
    raise SystemExit("Incomplete default shortcuts")
images = {}
for name in names:
    data = (output / name).read_bytes()
    if len(data) < 10_000 or not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise SystemExit(f"Missing or invalid screenshot: {name}")
    width, height = struct.unpack(">II", data[16:24])
    if width < 400 or height < 400:
        raise SystemExit(f"Unexpected dimensions for {name}: {width} x {height}")
    images[name] = {"width": width, "height": height, "sha256": hashlib.sha256(data).hexdigest()}
    print(name, width, height, len(data), "bytes")
manifest = {"version": os.environ["VERSION"], "commit": os.environ["GITHUB_SHA"],
            "shortcuts": shortcuts, "images": images}
(output / "Product.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PYTHON
    exit 0
fi

test "$#" -eq 0
images+=(Product.json)
for image in "${images[@]}"; do
    test -s "$previews/$image"
done
gh auth setup-git
remote="https://github.com/$GITHUB_REPOSITORY.git"
pictures="$RUNNER_TEMP/screenshots"
if git ls-remote --exit-code --heads "$remote" screenshots >/dev/null; then
  git clone --single-branch --branch screenshots --depth 1 "$remote" "$pictures"
else
  git init -b screenshots "$pictures"
  git -C "$pictures" remote add origin "$remote"
fi
cd "$pictures"
for image in "${images[@]}"; do
  cp "$previews/$image" .
done
git add -- "${images[@]}"
if ! git diff --cached --quiet; then
  git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit -m "Show Snip Snap Send $VERSION with sample tabs [skip ci]"
  git push origin HEAD:refs/heads/screenshots
fi
