#!/usr/bin/env python3

import argparse
import re
import sys
from pathlib import Path


VERSION_LINE_RE = re.compile(
    r"(?m)^(version:[ \t]*)(\d+)\.(\d+)\.(\d+)\+(\d+)([ \t]*\r?)$"
)
README_VERSION_RE = re.compile(
    r"(\*\*当前版本：\*\* `)(\d+\.\d+\.\d+\+\d+)(`（v)(\d+\.\d+\.\d+)(）)"
)
README_EN_VERSION_RE = re.compile(
    r"(\*\*Current version:\*\* `)(\d+\.\d+\.\d+\+\d+)(` \(v)(\d+\.\d+\.\d+)(\))"
)
README_VERSION_TARGETS = (
    ("README.md", README_VERSION_RE),
    ("README.en.md", README_EN_VERSION_RE),
)
TAG_RE = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")
CHANGELOG_HEADING_RE = re.compile(r"^## \[([^\]]+)\] - \d{4}-\d{2}-\d{2}\s*$")


class ReleaseError(Exception):
    pass


def default_root() -> Path:
    return Path(__file__).resolve().parents[1]


def read_text(path: Path) -> str:
    return path.read_bytes().decode("utf-8")


def write_text(path: Path, content: str) -> None:
    path.write_bytes(content.encode("utf-8"))


def read_current_version(root: Path) -> tuple[int, int, int, int]:
    content = read_text(root / "pubspec.yaml")
    match = VERSION_LINE_RE.search(content)
    if match is None:
        raise ReleaseError("pubspec.yaml 中未找到 Major.Minor.Patch+Build 版本号")
    return tuple(int(match.group(index)) for index in range(2, 6))


def update_version_files(root: Path, version: tuple[int, int, int, int]) -> str:
    version_text = "{}.{}.{}+{}".format(*version)
    semantic_text = "{}.{}.{}".format(*version[:3])

    pubspec_path = root / "pubspec.yaml"
    pubspec = read_text(pubspec_path)
    match = VERSION_LINE_RE.search(pubspec)
    if match is None:
        raise ReleaseError("pubspec.yaml 中未找到可更新的版本号")
    updated_pubspec = VERSION_LINE_RE.sub(
        lambda item: "{}{}{}".format(match.group(1), version_text, match.group(6)),
        pubspec,
        count=1,
    )
    write_text(pubspec_path, updated_pubspec)

    for filename, pattern in README_VERSION_TARGETS:
        readme_path = root / filename
        readme = read_text(readme_path)
        match = pattern.search(readme)
        if match is None:
            raise ReleaseError(f"{filename} 中未找到当前版本声明")
        updated_readme = pattern.sub(
            lambda item: "{}{}{}{}{}".format(
                item.group(1),
                version_text,
                item.group(3),
                semantic_text,
                item.group(5),
            ),
            readme,
            count=1,
        )
        write_text(readme_path, updated_readme)
    return version_text


def bump_version(root: Path, level: str, allow_major_zero: bool = False) -> str:
    major, minor, patch, build = read_current_version(root)
    if level == "major":
        if major == 0 and not allow_major_zero:
            raise ReleaseError("0.x 阶段不会自动升到 1.0.0；请先确认这是明确的产品里程碑")
        major += 1
        minor = 0
        patch = 0
    elif level == "minor":
        minor += 1
        patch = 0
    elif level == "patch":
        patch += 1
    else:
        raise ReleaseError(f"不支持的版本级别: {level}")
    return update_version_files(root, (major, minor, patch, build + 1))


def set_version(root: Path, target: str) -> str:
    match = SEMVER_RE.fullmatch(target.strip())
    if match is None:
        raise ReleaseError("目标版本必须使用 Major.Minor.Patch 格式")
    _, _, _, build = read_current_version(root)
    version = tuple(int(match.group(index)) for index in range(1, 4))
    return update_version_files(root, (*version, build + 1))


def release_notes(root: Path, tag: str) -> str:
    match = TAG_RE.fullmatch(tag)
    if match is None:
        raise ReleaseError("标签必须使用 vMajor.Minor.Patch 格式")
    version = ".".join(match.groups())
    lines = read_text(root / "CHANGELOG.md").splitlines(keepends=True)
    start = None
    for index, line in enumerate(lines):
        heading = CHANGELOG_HEADING_RE.fullmatch(line.rstrip("\r\n"))
        if heading is not None and heading.group(1) == version:
            start = index + 1
            break
    if start is None:
        raise ReleaseError(f"CHANGELOG.md 中未找到 {version} 的更新记录")
    body = []
    for line in lines[start:]:
        if CHANGELOG_HEADING_RE.fullmatch(line.rstrip("\r\n")) is not None:
            break
        body.append(line)
    notes = "".join(body).replace("\r\n", "\n").replace("\r", "\n").strip()
    if not notes:
        raise ReleaseError(f"{version} 的更新记录为空")
    return notes + "\n"


def verify_release(root: Path, tag: str) -> str:
    major, minor, patch, build = read_current_version(root)
    version_text = f"{major}.{minor}.{patch}+{build}"
    semantic_text = f"{major}.{minor}.{patch}"
    if tag != f"v{semantic_text}":
        raise ReleaseError(f"标签 {tag} 与 pubspec.yaml 版本 {version_text} 不一致")

    for filename, pattern in README_VERSION_TARGETS:
        readme = read_text(root / filename)
        readme_match = pattern.search(readme)
        if readme_match is None:
            raise ReleaseError(f"{filename} 中未找到当前版本声明")
        if readme_match.group(2) != version_text or readme_match.group(4) != semantic_text:
            raise ReleaseError(f"{filename} 中的当前版本与 pubspec.yaml 不一致")

    changelog = read_text(root / "CHANGELOG.md")
    headings = [
        match.group(1)
        for line in changelog.splitlines()
        if (match := CHANGELOG_HEADING_RE.fullmatch(line)) is not None
    ]
    if not headings or headings[0] != semantic_text:
        raise ReleaseError("CHANGELOG.md 的最新版本记录与当前版本不一致")
    if headings.count(semantic_text) != 1:
        raise ReleaseError(f"CHANGELOG.md 中 {semantic_text} 的更新记录必须且只能出现一次")

    release_notes(root, tag)
    return version_text


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="ASMR Club Client 发布版本工具")
    parser.add_argument("--root", type=Path, default=default_root())
    subparsers = parser.add_subparsers(dest="command", required=True)

    bump_parser = subparsers.add_parser("bump", help="递增版本并同步 README/README.en")
    bump_parser.add_argument("level", choices=("major", "minor", "patch"))
    bump_parser.add_argument("--allow-major-zero", action="store_true")

    set_parser = subparsers.add_parser("set-version", help="设置明确的目标版本并同步 README/README.en")
    set_parser.add_argument("version")

    verify_parser = subparsers.add_parser("verify", help="校验版本、README、更新日志和标签")
    verify_parser.add_argument("tag")

    notes_parser = subparsers.add_parser("notes", help="提取 GitHub Release 正文")
    notes_parser.add_argument("tag")
    return parser


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8")
    args = build_parser().parse_args()
    try:
        if args.command == "bump":
            print(bump_version(args.root, args.level, args.allow_major_zero))
        elif args.command == "set-version":
            print(set_version(args.root, args.version))
        elif args.command == "verify":
            print(verify_release(args.root, args.tag))
        elif args.command == "notes":
            sys.stdout.write(release_notes(args.root, args.tag))
    except ReleaseError as error:
        print(f"发布校验失败: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
