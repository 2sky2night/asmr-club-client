import tempfile
import unittest
from pathlib import Path

import release_tools


class ReleaseToolsTest(unittest.TestCase):
    def create_project(self, root: Path) -> None:
        (root / "pubspec.yaml").write_text("name: demo\nversion: 0.4.0+5\n", encoding="utf-8")
        (root / "README.md").write_text(
            "**当前版本：** `0.4.0+5`（v0.4.0）\n",
            encoding="utf-8",
        )
        (root / "README.en.md").write_text(
            "**Current version:** `0.4.0+5` (v0.4.0)\n",
            encoding="utf-8",
        )
        (root / "CHANGELOG.md").write_text(
            "## [0.4.0] - 2026-05-02\n\n### 新功能\n\n- 旧版本内容\n",
            encoding="utf-8",
        )

    def test_minor_bump_updates_version_and_build_number(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            version = release_tools.bump_version(root, "minor")

            self.assertEqual(version, "0.5.0+6")
            self.assertIn("version: 0.5.0+6", (root / "pubspec.yaml").read_text(encoding="utf-8"))
            self.assertIn("0.5.0+6", (root / "README.md").read_text(encoding="utf-8"))
            self.assertIn("0.5.0+6", (root / "README.en.md").read_text(encoding="utf-8"))
            self.assertIn("(v0.5.0)", (root / "README.en.md").read_text(encoding="utf-8"))

    def test_major_bump_is_blocked_before_one_point_zero(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.bump_version(root, "major")

    def test_verify_and_extract_release_notes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.bump_version(root, "minor")
            changelog = root / "CHANGELOG.md"
            changelog.write_text(
                "## [0.5.0] - 2027-01-02\n\n### 新功能\n\n- 支持新的发布流程\n\n"
                + changelog.read_text(encoding="utf-8"),
                encoding="utf-8",
            )

            version = release_tools.verify_release(root, "v0.5.0")
            notes = release_tools.release_notes(root, "v0.5.0")

            self.assertEqual(version, "0.5.0+6")
            self.assertEqual(notes, "### 新功能\n\n- 支持新的发布流程\n")

    def test_verify_rejects_mismatched_tag(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.verify_release(root, "v0.4.1")

    def test_verify_rejects_english_readme_version_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.bump_version(root, "minor")
            (root / "CHANGELOG.md").write_text(
                "## [0.5.0] - 2027-01-02\n\n- 测试\n\n", encoding="utf-8"
            )
            (root / "README.en.md").write_text(
                "**Current version:** `0.4.0+5` (v0.4.0)\n", encoding="utf-8"
            )

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.verify_release(root, "v0.5.0")


if __name__ == "__main__":
    unittest.main()
