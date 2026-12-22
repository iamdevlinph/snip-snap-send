"""Prepare Snip Snap Send release files locally or validate them without writing."""

import argparse
import re
import subprocess
from pathlib import Path

VERSION = Path("VERSION")
NOTES = Path("RELEASE_NOTES.md")
INITIAL = (0, 1, 0)
KINDS = ("major", "minor", "patch", "none")


def git(*args):
    result = subprocess.run(["git", *args], capture_output=True, text=True)
    if result.returncode:
        raise ValueError(result.stderr.strip() or f"git {' '.join(args)} failed")
    return result.stdout.strip()


def parse(value):
    parts = value.strip().split(".")
    if len(parts) != 3 or not all(re.fullmatch(r"0|[1-9][0-9]*", p) for p in parts):
        raise ValueError(f"Expected a major.minor.patch version, got {value!r}")
    return tuple(map(int, parts))


def format_version(version):
    return ".".join(map(str, version))


def next_versions(base):
    major, minor, patch = base
    return {
        "major": (major + 1, 0, 0),
        "minor": (major, minor + 1, 0),
        "patch": (major, minor, patch + 1),
    }


def changes(text):
    """Compare the actual changes, independent of the reusable installation guide."""
    body = re.split(r"^## Install\s*$", text, maxsplit=1, flags=re.MULTILINE)[0].strip()
    lines = body.splitlines()
    if lines and lines[0].startswith("## "):
        lines = body.partition("\n")[2].strip().splitlines()
    if not lines or any(not re.fullmatch(r"- \S.*", line) for line in lines):
        raise ValueError("Use a nonempty '- ' bullet per change before the optional Install section")
    return " ".join(" ".join(lines).split())


def replacement_notes(path):
    text = path.read_text(encoding="utf-8").strip()
    changes(text)
    if path == NOTES:
        return text
    # A file of bullets replaces only the changes. A full document can also
    # update the title, installation procedure or compatibility details.
    if text.startswith("- ") and "\n## Install" not in text:
        old = NOTES.read_text(encoding="utf-8").strip()
        title = old.splitlines()[0] if old.startswith("## ") else ""
        install = old.partition("\n## Install")[2]
        if title:
            text = title + "\n\n" + text
        if install:
            text += "\n\n## Install" + install
    return text


def tagged_notes(version):
    ref = f"refs/tags/v{format_version(version)}"
    git("merge-base", "--is-ancestor", ref, "HEAD")
    if parse(git("show", f"{ref}:VERSION")) != version:
        raise ValueError(f"{ref} and tagged VERSION disagree")
    return git("show", f"{ref}:RELEASE_NOTES.md")


def candidate(current, notes, kind):
    if Path(git("rev-parse", "--show-toplevel")).resolve() != Path.cwd().resolve():
        raise ValueError("Run from the repository root")
    if git("rev-parse", "--is-shallow-repository") != "false":
        raise ValueError("Fetch full Git history and tags before releasing")

    if kind == "none":
        if parse(git("show", "HEAD:VERSION")) != current or git("show", "HEAD:RELEASE_NOTES.md") != notes.strip():
            raise ValueError("A non-release change must preserve VERSION and RELEASE_NOTES.md")
        return current

    tags = sorted(parse(tag[1:]) for tag in git("tag", "--list", "v*").splitlines())
    if tags and not kind and current == tags[-1]:
        # A failed upload can leave a tag pointing at this exact candidate.
        ref = f"refs/tags/v{format_version(current)}"
        if git("rev-parse", f"{ref}^{{commit}}") != git("rev-parse", "HEAD"):
            raise ValueError("This version already belongs to another commit")
        if notes.strip() != tagged_notes(current):
            raise ValueError("The candidate notes differ from the tagged notes")
        tags.pop()

    if not tags:
        if current != INITIAL:
            raise ValueError("The first release must use 0.1.0. Check fetched tags")
        return current

    base = tags[-1]
    choices = next_versions(base)
    if kind:
        # A rerun may already have applied this change. An unpublished bump in
        # HEAD is a candidate to repair, not another version to increment.
        head = parse(git("show", "HEAD:VERSION"))
        if head != base and head not in choices.values():
            raise ValueError("HEAD:VERSION conflicts with the latest tag")
        expected = max(head, choices[kind])
        if current not in (head, expected):
            raise ValueError("Conflicting manual VERSION edit")
    if current not in choices.values() and not (kind and current == base):
        raise ValueError(f"Expected one SemVer increment from {format_version(base)}")
    previous = tagged_notes(base)
    if changes(notes) == changes(previous):
        raise ValueError("Update RELEASE_NOTES.md for the new version")
    # Correcting an unpublished candidate retains its bump unless scope grew.
    return expected if kind else current


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", nargs="?", choices=KINDS)
    parser.add_argument("--check", action="store_true", help="validate without writing")
    parser.add_argument("--notes-file", type=Path, help="new release bullets")
    args = parser.parse_args()
    if args.check == bool(args.kind) or (args.check and args.notes_file):
        parser.error("choose --check or a bump type with optional --notes-file")
    if args.kind == "none" and args.notes_file:
        parser.error("none does not accept replacement notes")
    try:
        notes = replacement_notes(args.notes_file or NOTES)
        value = VERSION.read_text(encoding="utf-8")
        current = parse(value)
        if value not in (format_version(current), format_version(current) + "\n"):
            raise ValueError("VERSION should have one line with no extra spaces")
        version = format_version(candidate(current, notes, args.kind))
        if not args.check and args.kind != "none":
            if args.notes_file:
                NOTES.write_text(notes.strip() + "\n", encoding="utf-8")
            VERSION.write_text(version + "\n", encoding="utf-8")
        print(version)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
