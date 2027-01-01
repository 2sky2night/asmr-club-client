#!/usr/bin/env python3

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path


VERSION_LINE_RE = re.compile(
    r"(?m)^(version:[ \t]*)(\d+)\.(\d+)\.(\d+)(?:-(beta)\.([1-9]\d*))?\+(\d+)([ \t]*\r?)$"
)
README_VERSION_RE = re.compile(
    r"(\*\*当前版本：\*\* `)(\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?\+\d+)(`（v)(\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?)(）)"
)
README_EN_VERSION_RE = re.compile(
    r"(\*\*Current version:\*\* `)(\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?\+\d+)(` \(v)(\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?)(\))"
)
README_VERSION_TARGETS = (
    ("README.md", README_VERSION_RE),
    ("README.en.md", README_EN_VERSION_RE),
)
TAG_RE = re.compile(r"^v(\d+)\.(\d+)\.(\d+)(?:-beta\.([1-9]\d*))?$")
SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")
CHANGELOG_HEADING_RE = re.compile(r"^## \[([^\]]+)\] - \d{4}-\d{2}-\d{2}\s*$")


class ReleaseError(Exception):
    pass


@dataclass(frozen=True)
class Version:
    major: int
    minor: int
    patch: int
    build: int
    prerelease: str | None = None

    @property
    def base_text(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"

    @property
    def semantic_text(self) -> str:
        return self.base_text + (f"-{self.prerelease}" if self.prerelease else "")

    @property
    def version_text(self) -> str:
        return f"{self.semantic_text}+{self.build}"


def default_root() -> Path:
    return Path(__file__).resolve().parents[1]


def read_text(path: Path) -> str:
    return path.read_bytes().decode("utf-8")


def write_text(path: Path, content: str) -> None:
    path.write_bytes(content.encode("utf-8"))


def read_current_version(root: Path) -> Version:
    content = read_text(root / "pubspec.yaml")
    match = VERSION_LINE_RE.search(content)
    if match is None:
        raise ReleaseError(
            "pubspec.yaml 中未找到 Major.Minor.Patch+Build 或 Major.Minor.Patch-beta.n+Build 版本号"
        )
    prerelease = f"{match.group(5)}.{match.group(6)}" if match.group(5) else None
    return Version(
        int(match.group(2)),
        int(match.group(3)),
        int(match.group(4)),
        int(match.group(7)),
        prerelease,
    )


def update_version_files(root: Path, version: Version) -> str:
    version_text = version.version_text
    semantic_text = version.semantic_text

    pubspec_path = root / "pubspec.yaml"
    pubspec = read_text(pubspec_path)
    match = VERSION_LINE_RE.search(pubspec)
    if match is None:
        raise ReleaseError("pubspec.yaml 中未找到可更新的版本号")
    updated_pubspec = VERSION_LINE_RE.sub(
        lambda item: "{}{}{}".format(match.group(1), version_text, match.group(8)),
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
    current = read_current_version(root)
    if current.prerelease is not None:
        raise ReleaseError("当前版本是体验版，请先执行 promote 转正，不能直接正式升版")
    if level == "major":
        if current.major == 0 and not allow_major_zero:
            raise ReleaseError("0.x 阶段不会自动升到 1.0.0；请先确认这是明确的产品里程碑")
        major, minor, patch = current.major + 1, 0, 0
    elif level == "minor":
        major, minor, patch = current.major, current.minor + 1, 0
    elif level == "patch":
        major, minor, patch = current.major, current.minor, current.patch + 1
    else:
        raise ReleaseError(f"不支持的版本级别: {level}")
    return update_version_files(root, Version(major, minor, patch, current.build + 1))


def set_version(root: Path, target: str) -> str:
    match = SEMVER_RE.fullmatch(target.strip())
    if match is None:
        raise ReleaseError("目标版本必须使用 Major.Minor.Patch 格式")
    current = read_current_version(root)
    if current.prerelease is not None:
        raise ReleaseError("当前版本是体验版，请先执行 promote 转正，不能直接设置正式版本")
    version = tuple(int(match.group(index)) for index in range(1, 4))
    return update_version_files(root, Version(*version, current.build + 1))


def target_base_text(base: tuple[int, int, int]) -> str:
    return "{}.{}.{}".format(*base)


def prerelease_version(root: Path, target: str, allow_major_zero: bool = False) -> str:
    match = SEMVER_RE.fullmatch(target.strip())
    if match is None:
        raise ReleaseError("目标版本必须使用 Major.Minor.Patch 格式")
    target_base = tuple(int(match.group(index)) for index in range(1, 4))
    current = read_current_version(root)
    current_base = (current.major, current.minor, current.patch)
    if current.major == 0 and target_base[0] > 0 and not allow_major_zero:
        raise ReleaseError("0.x 阶段不会自动发布 1.x 体验版；只有明确要求时才加 --allow-major-zero")
    if current.prerelease is not None:
        if current_base != target_base:
            raise ReleaseError(
                f"当前处于 {current.semantic_text} 体验版，不能发布其他目标 "
                f"{target_base_text(target_base)} 的体验版"
            )
        beta_number = int(current.prerelease.rsplit(".", 1)[1]) + 1
    else:
        if target_base <= current_base:
            raise ReleaseError(
                f"体验版目标 {target_base_text(target_base)} 必须高于当前正式版本 {current.semantic_text}"
            )
        beta_number = 1
    version = Version(*target_base, current.build + 1, f"beta.{beta_number}")
    return update_version_files(root, version)


def promote_version(root: Path, target: str) -> str:
    match = SEMVER_RE.fullmatch(target.strip())
    if match is None:
        raise ReleaseError("目标版本必须使用 Major.Minor.Patch 格式")
    current = read_current_version(root)
    if current.prerelease is None:
        raise ReleaseError("当前版本不是体验版，无法执行转正")
    target_base = tuple(int(match.group(index)) for index in range(1, 4))
    if current.base_text != target_base_text(target_base):
        raise ReleaseError(
            f"转正目标 {target_base_text(target_base)} 与当前体验版 {current.semantic_text} 不一致"
        )
    version = Version(current.major, current.minor, current.patch, current.build + 1)
    return update_version_files(root, version)


def tag_version(tag: str) -> str:
    match = TAG_RE.fullmatch(tag)
    if match is None:
        raise ReleaseError("标签必须使用 vMajor.Minor.Patch 或 vMajor.Minor.Patch-beta.n 格式")
    version = ".".join(match.groups()[:3])
    if match.group(4) is not None:
        version += f"-beta.{match.group(4)}"
    return version


def release_notes(root: Path, tag: str) -> str:
    version = tag_version(tag)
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
    current = read_current_version(root)
    version_text = current.version_text
    semantic_text = current.semantic_text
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

    prerelease_parser = subparsers.add_parser(
        "prerelease", help="创建或递增体验版版本号并同步 README/README.en"
    )
    prerelease_parser.add_argument("target")
    prerelease_parser.add_argument("--allow-major-zero", action="store_true")

    promote_parser = subparsers.add_parser("promote", help="将体验版转为正式版并递增构建号")
    promote_parser.add_argument("target")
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
        elif args.command == "prerelease":
            print(prerelease_version(args.root, args.target, args.allow_major_zero))
        elif args.command == "promote":
            print(promote_version(args.root, args.target))
    except ReleaseError as error:
        print(f"发布校验失败: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
