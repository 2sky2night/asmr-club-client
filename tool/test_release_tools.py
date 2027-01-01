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

    def add_changelog_entry(self, root: Path, version: str) -> None:
        changelog = root / "CHANGELOG.md"
        changelog.write_text(
            f"## [{version}] - 2027-01-02\n\n### 新功能\n\n- 体验版内容\n\n"
            + changelog.read_text(encoding="utf-8"),
            encoding="utf-8",
        )

    def test_prerelease_starts_at_beta_one_and_syncs_version_files(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            version = release_tools.prerelease_version(root, "0.5.0")

            self.assertEqual(version, "0.5.0-beta.1+6")
            self.assertIn("version: 0.5.0-beta.1+6", (root / "pubspec.yaml").read_text(encoding="utf-8"))
            self.assertIn("`0.5.0-beta.1+6`（v0.5.0-beta.1）", (root / "README.md").read_text(encoding="utf-8"))
            self.assertIn("`0.5.0-beta.1+6` (v0.5.0-beta.1)", (root / "README.en.md").read_text(encoding="utf-8"))

    def test_prerelease_increments_beta_and_build(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")

            version = release_tools.prerelease_version(root, "0.5.0")

            self.assertEqual(version, "0.5.0-beta.2+7")
            self.assertIn("`0.5.0-beta.2+7`（v0.5.0-beta.2）", (root / "README.md").read_text(encoding="utf-8"))

    def test_prerelease_rejects_other_target(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.prerelease_version(root, "0.6.0")

    def test_prerelease_target_must_be_higher_than_formal_version(self) -> None:
        for target in ("0.4.0", "0.3.0"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                self.create_project(root)

                with self.assertRaises(release_tools.ReleaseError):
                    release_tools.prerelease_version(root, target)

    def test_prerelease_blocks_major_zero_jump_without_flag(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.prerelease_version(root, "1.0.0")

            version = release_tools.prerelease_version(root, "1.0.0", allow_major_zero=True)
            self.assertEqual(version, "1.0.0-beta.1+6")

    def test_verify_and_extract_beta_release_notes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")
            self.add_changelog_entry(root, "0.5.0-beta.1")

            version = release_tools.verify_release(root, "v0.5.0-beta.1")
            notes = release_tools.release_notes(root, "v0.5.0-beta.1")

            self.assertEqual(version, "0.5.0-beta.1+6")
            self.assertEqual(notes, "### 新功能\n\n- 体验版内容\n")
            with self.assertRaises(release_tools.ReleaseError):
                release_tools.verify_release(root, "v0.5.0")

    def test_verify_rejects_beta_tag_for_formal_version(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.verify_release(root, "v0.4.0-beta.1")

    def test_promote_beta_to_formal_release(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")
            release_tools.prerelease_version(root, "0.5.0")

            version = release_tools.promote_version(root, "0.5.0")

            self.assertEqual(version, "0.5.0+8")
            self.assertIn("version: 0.5.0+8", (root / "pubspec.yaml").read_text(encoding="utf-8"))
            self.assertIn("`0.5.0+8`（v0.5.0）", (root / "README.md").read_text(encoding="utf-8"))
            self.assertIn("`0.5.0+8` (v0.5.0)", (root / "README.en.md").read_text(encoding="utf-8"))
            self.add_changelog_entry(root, "0.5.0")
            self.assertEqual(release_tools.verify_release(root, "v0.5.0"), "0.5.0+8")
            self.assertEqual(release_tools.release_notes(root, "v0.5.0"), "### 新功能\n\n- 体验版内容\n")
            with self.assertRaises(release_tools.ReleaseError):
                release_tools.promote_version(root, "0.5.0")

    def test_promote_rejects_wrong_target(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.promote_version(root, "0.6.0")

    def test_bump_and_set_version_reject_prerelease_version(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.create_project(root)
            release_tools.prerelease_version(root, "0.5.0")

            with self.assertRaises(release_tools.ReleaseError):
                release_tools.bump_version(root, "minor")
            with self.assertRaises(release_tools.ReleaseError):
                release_tools.set_version(root, "0.6.0")


if __name__ == "__main__":
    unittest.main()
