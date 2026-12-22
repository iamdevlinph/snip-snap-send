"""Validate sample renders from one build and sync the Snip Snap Send site."""
import argparse
import hashlib
import json
import re
import struct
from pathlib import Path

NAMES = ("Editor.png", "Combine.png", "Result.png", "Hotkeys.png")


def sync(source, site, commit, check):
    manifest = json.loads((source / "Product.json").read_text(encoding="utf-8"))
    if not re.fullmatch(r"[a-f0-9]{40}", commit) or manifest["commit"] != commit:
        raise ValueError("The preview commit differs from the tested app commit")
    if not (site / "src/pages/apps/snip-snap-send.astro").is_file():
        raise ValueError("Expected the projects.devlin.ph checkout")
    if set(manifest["images"]) != set(NAMES):
        raise ValueError("Unexpected screenshot list")
    keys = manifest["shortcuts"]
    rows = keys["global"]
    if (len(rows) != 9 or any(len(row) != 2 or not all(isinstance(v, str) and v for v in row) for row in rows)
            or len({row[1] for row in rows}) != len(rows) or not isinstance(keys["copyColor"], str)
            or not keys["copyColor"]):
        raise ValueError("Invalid shortcut list")
    public = {"global": rows, "copyColor": keys["copyColor"], "screens": {}}
    outputs = {}
    for name in NAMES:
        data = (source / name).read_bytes()
        meta = manifest["images"][name]
        digest = hashlib.sha256(data).hexdigest()
        if data[:8] != b"\x89PNG\r\n\x1a\n" or digest != meta["sha256"]:
            raise ValueError(f"Wrong screenshot for this build: {name}")
        w, h = struct.unpack(">II", data[16:24])
        if (w, h) != (meta["width"], meta["height"]) or min(w, h) < 400:
            raise ValueError(f"Invalid dimensions for {name}")
        public["screens"][Path(name).stem.lower()] = {"width": w, "height": h, "revision": digest[:12]}
        outputs[site / "public/apps/snip-snap-send" / name.lower()] = data
    outputs[site / "src/data/snip-snap-send.json"] = (json.dumps(public, ensure_ascii=False, indent=2) + "\n").encode()
    changed = [p for p, data in outputs.items() if not p.is_file() or p.read_bytes() != data]
    if check and changed:
        raise ValueError("Outdated site files: " + ", ".join(p.name for p in changed))
    for path in changed:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(outputs[path])
    print(f"Verified {len(NAMES)} screenshots and default shortcuts, updated {len(changed)} files")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("site", type=Path)
    parser.add_argument("commit")
    parser.add_argument("--check", action="store_true")
    try:
        sync(**vars(parser.parse_args()))
    except (KeyError, TypeError, ValueError, OSError, struct.error) as exc:
        parser.error(str(exc))
