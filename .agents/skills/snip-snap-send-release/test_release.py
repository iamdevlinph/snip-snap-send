"""Exercise the release CLI in isolated repositories without a remote."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HELPER = Path(__file__).resolve().with_name("bump.py")


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.version = self.root / "VERSION"
        self.notes = self.root / "RELEASE_NOTES.md"
        self.git("init", "-q")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.git("config", "tag.gpgsign", "false")
        self.version.write_text("0.1.0\n")
        self.notes.write_text("- Capture a region in its own tab.\n")
        self.commit()

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def commit(self):
        self.git("add", "VERSION", "RELEASE_NOTES.md")
        self.git("commit", "-qm", "Test fixture", "--allow-empty")

    def release(self, *args, fails=False):
        result = subprocess.run(
            [sys.executable, str(HELPER), *args], cwd=self.root, capture_output=True, text=True
        )
        self.assertEqual(result.returncode, 2 if fails else 0, result.stderr)
        return result.stdout.strip()

    def test_install_section_survives_replacing_release_bullets(self):
        header = "## Snip Snap Send for macOS\n\n"
        install = "\n\n## Install\n\n1. Drag the app to Applications.\n"
        self.notes.write_text(header + "- Edit images.\n- Combine images." + install)
        self.commit()
        self.assertEqual(self.release("--check"), "0.1.0")
        self.git("tag", "v0.1.0")
        self.notes.write_text(header + "- Edit images.\n- Combine images." + install + "2. Open the app.\n")
        self.release("patch", fails=True)
        self.git("restore", "RELEASE_NOTES.md")
        (self.root / "changes.md").write_text("- Improve region selection.\n")
        self.assertEqual(self.release("patch", "--notes-file", "changes.md"), "0.1.1")
        self.assertEqual(self.notes.read_text(), header + "- Improve region selection." + install)
        self.assertEqual(self.release("--check"), "0.1.1")

    def test_invalid_install_only_notes_and_extra_version_whitespace(self):
        self.notes.write_text("## Snip Snap Send\n\n## Install\n\n- Open the disk image.\n")
        self.release("--check", fails=True)
        self.git("restore", "RELEASE_NOTES.md")
        self.version.write_text(" 0.1.0\n")
        self.release("--check", fails=True)

    def test_initial_release_can_be_retried_on_a_corrected_commit(self):
        self.git("commit", "--allow-empty", "-qm", "Retry release v0.1.0")
        self.assertEqual(self.release("patch"), "0.1.0")
        self.assertEqual(self.release("--check"), "0.1.0")
        self.assertEqual(self.git("tag"), "")

    def test_first_release_keeps_version(self):
        self.assertEqual(self.release("minor"), "0.1.0")
        self.assertEqual(self.release("--check"), "0.1.0")
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.version.write_text("0.2.0\n")
        self.release("--check", fails=True)

    def test_prepare_notes_and_retry_without_double_bump(self):
        self.git("tag", "v0.1.0")
        (self.root / "new.md").write_text("- Improve PNG export.\n")
        self.assertEqual(self.release("patch", "--notes-file", "new.md"), "0.1.1")
        self.assertEqual(self.notes.read_text(), "- Improve PNG export.\n")
        self.assertEqual(self.release("patch"), "0.1.1")
        self.commit()
        self.assertEqual(self.release("patch"), "0.1.1")
        self.assertEqual(self.release("--check"), "0.1.1")
        self.assertEqual(self.git("tag"), "v0.1.0")

    def test_scope_grows_or_needs_a_fix_before_publication(self):
        self.git("tag", "v0.1.0")
        self.notes.write_text("- Add a blur tool.\n")
        self.assertEqual(self.release("minor"), "0.2.0")
        self.commit()
        self.assertEqual(self.release("patch"), "0.2.0")
        self.assertEqual(self.release("major"), "1.0.0")

    def test_missing_empty_or_unchanged_notes_fail_before_writing(self):
        self.git("tag", "v0.1.0")
        for text in ["", "  ", "- ", "No bullet", self.notes.read_text() + "\n"]:
            (self.root / "new.md").write_text(text)
            self.release("patch", "--notes-file", "new.md", fails=True)
        self.release("patch", "--notes-file", "missing.md", fails=True)
        self.assertEqual(self.git("diff"), "")
        self.version.write_text("0.1.1\n")
        self.release("--check", fails=True)

    def test_invalid_or_conflicting_versions(self):
        self.git("tag", "v0.1.0")
        self.notes.write_text("- Fix screen selection.\n")
        for value in ["1.0", "01.2.3", "0.1.1-beta", "0.1.4", "0.0.9"]:
            self.version.write_text(value)
            self.release("patch", fails=True)
            self.release("--check", fails=True)

    def test_tag_retry_only_for_exact_commit_and_notes(self):
        self.git("tag", "v0.1.0")
        self.assertEqual(self.release("--check"), "0.1.0")
        self.notes.write_text("- Changed after tagging.\n")
        self.release("--check", fails=True)
        self.git("restore", "RELEASE_NOTES.md")
        self.commit()
        self.release("--check", fails=True)

    def test_none_preserves_files_and_rejects_edits(self):
        self.git("tag", "v0.1.0")
        self.assertEqual(self.release("none"), "0.1.0")
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.release("none", "--notes-file", "RELEASE_NOTES.md", fails=True)
        self.notes.write_text("- Unexpected edit.\n")
        self.release("none", fails=True)
        self.assertEqual(self.notes.read_text(), "- Unexpected edit.\n")

    def test_conflicting_manual_bump_is_rejected(self):
        self.git("tag", "v0.1.0")
        self.version.write_text("1.0.0\n")
        self.notes.write_text("- Fix color picking.\n")
        self.release("patch", fails=True)
        self.assertEqual(self.version.read_text(), "1.0.0\n")

    def test_tag_version_disagreement(self):
        self.git("tag", "v0.2.0")
        self.version.write_text("0.2.1\n")
        self.notes.write_text("- Fix the capture overlay.\n")
        self.release("--check", fails=True)

    def test_retry_validates_previous_notes_even_after_tagging(self):
        self.git("tag", "v0.1.0")
        self.version.write_text("0.1.1\n")
        self.commit()
        self.git("tag", "v0.1.1")
        self.release("--check", fails=True)

    def test_numeric_order_and_read_only_check(self):
        self.version.write_text("0.9.0\n")
        self.commit()
        self.git("tag", "v0.9.0")
        self.version.write_text("0.10.0\n")
        self.commit()
        self.git("tag", "v0.10.0")
        self.notes.write_text("- Fix the PNG filename.\n")
        self.assertEqual(self.release("patch"), "0.10.1")
        before = self.git("diff")
        self.assertEqual(self.release("--check"), "0.10.1")
        self.assertEqual(self.git("diff"), before)


if __name__ == "__main__":
    unittest.main()
