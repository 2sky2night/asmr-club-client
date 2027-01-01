#!/usr/bin/env python3

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


API_ROOT = "https://api.github.com"
BETA_TAG_RE = re.compile(r"^v\d+\.\d+\.\d+-beta\.[1-9]\d*$")


def request_json(path: str) -> dict:
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "asmr-club-release-skill",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(f"{API_ROOT}{path}", headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"GitHub API 返回 {error.code}: {detail}") from error
    except urllib.error.URLError as error:
        raise RuntimeError(f"无法连接 GitHub API: {error.reason}") from error


def latest_run(repository: str, sha: str, workflow_name: str) -> dict | None:
    query = urllib.parse.urlencode({"head_sha": sha, "per_page": 50})
    data = request_json(f"/repos/{repository}/actions/runs?{query}")
    runs = [
        run
        for run in data.get("workflow_runs", [])
        if run.get("name") == workflow_name and run.get("head_sha") == sha
    ]
    if not runs:
        return None
    return max(runs, key=lambda run: run.get("created_at", ""))


def wait_for_workflow(
    repository: str,
    sha: str,
    workflow_name: str,
    timeout: int,
) -> dict:
    deadline = time.monotonic() + timeout
    announced = False
    while time.monotonic() < deadline:
        run = latest_run(repository, sha, workflow_name)
        if run is not None and run.get("status") == "completed":
            conclusion = run.get("conclusion")
            if conclusion != "success":
                raise RuntimeError(
                    f"{workflow_name} 失败（{conclusion}）: {run.get('html_url', '')}"
                )
            return run
        if not announced:
            if run is None:
                print(f"等待 {workflow_name} 启动...", flush=True)
            else:
                print(f"等待 {workflow_name} 完成: {run.get('html_url', '')}", flush=True)
            announced = True
        time.sleep(15)
    raise RuntimeError(f"等待 {workflow_name} 超时（{timeout} 秒）")


def wait_for_ci(repository: str, sha: str, timeout: int) -> dict:
    run = wait_for_workflow(repository, sha, "CI", timeout)
    print(f"CI 已通过: {run.get('html_url', '')}")
    return run


def wait_for_release(repository: str, tag: str, timeout: int) -> dict:
    encoded_tag = urllib.parse.quote(tag, safe="")
    expected_prerelease = BETA_TAG_RE.fullmatch(tag) is not None
    commit = request_json(
        f"/repos/{repository}/commits/{urllib.parse.quote(tag, safe='')}"
    )
    sha = commit["sha"]
    run = wait_for_workflow(repository, sha, "Release", timeout)
    release = request_json(f"/repos/{repository}/releases/tags/{encoded_tag}")
    if release.get("draft"):
        raise RuntimeError("发布流程已结束，但 Release 仍是草稿")
    if bool(release.get("prerelease")) != expected_prerelease:
        expected_text = "预发布" if expected_prerelease else "正式版本"
        raise RuntimeError(f"Release 状态与标签不一致，应为{expected_text}")
    assets = {asset["name"] for asset in release.get("assets", [])}
    expected = {
        f"asmr-club-client-{tag}.apk",
        f"asmr-club-client-{tag}.apk.sha256",
    }
    missing = sorted(expected - assets)
    if missing:
        raise RuntimeError(f"Release 缺少产物: {', '.join(missing)}")
    print(f"Release 已发布: {release.get('html_url', run.get('html_url', ''))}")
    return release


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8")

    parser = argparse.ArgumentParser(description="等待 GitHub Actions 与 Release")
    subparsers = parser.add_subparsers(dest="command", required=True)

    ci_parser = subparsers.add_parser("ci")
    ci_parser.add_argument("repository")
    ci_parser.add_argument("sha")
    ci_parser.add_argument("--timeout", type=int, default=1800)

    release_parser = subparsers.add_parser("release")
    release_parser.add_argument("repository")
    release_parser.add_argument("tag")
    release_parser.add_argument("--timeout", type=int, default=2700)

    args = parser.parse_args()
    try:
        if args.command == "ci":
            wait_for_ci(args.repository, args.sha, args.timeout)
        else:
            wait_for_release(args.repository, args.tag, args.timeout)
    except RuntimeError as error:
        print(f"发布等待失败: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
