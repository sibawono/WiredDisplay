#!/usr/bin/env python3
"""Generate an AltStore / SideStore / SignRelay compatible source.json
from GitHub Releases for WiredDisplay.

Usage:
  scripts/generate-source-json.py --repo sibawono/WiredDisplay --output source.json
  scripts/generate-source-json.py --releases-json releases.json --output source.json
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any


DEFAULT_REPO = "sibawono/WiredDisplay"
BUNDLE_ID = "dev.wireddisplay.client"
DEFAULT_MIN_OS = "17.0"
VERSION_RE = re.compile(r"^v?(\d+(?:\.\d+){1,3})$")


def detect_min_os(repo_root: Path) -> str:
    pbxproj = (
        repo_root
        / "iPadOSClient"
        / "WiredDisplayClient"
        / "WiredDisplayClient.xcodeproj"
        / "project.pbxproj"
    )
    if pbxproj.is_file():
        text = pbxproj.read_text(encoding="utf-8", errors="replace")
        m = re.search(r"IPHONEOS_DEPLOYMENT_TARGET\s*=\s*([0-9.]+);", text)
        if m:
            return m.group(1)
    return DEFAULT_MIN_OS


def clean_release_notes(body: str | None, version: str) -> str:
    if not body:
        return f"WiredDisplay {version}"
    lines = body.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    out: list[str] = []
    skip = False
    for line in lines:
        if line.startswith("## "):
            skip = line.startswith("## Downloads")
        if not skip:
            out.append(line)
    cleaned = "\n".join(out).strip()
    return cleaned or f"WiredDisplay {version}"


def version_sort_key(version: str, date: str) -> tuple[tuple[int, ...], str]:
    parts = tuple(int(p) for p in version.split("."))
    return (parts, date)


def fetch_releases(repo: str) -> list[dict[str, Any]]:
    cmd = ["gh", "api", "--paginate", f"repos/{repo}/releases?per_page=100"]
    proc = subprocess.run(cmd, check=True, capture_output=True, text=True)
    # `gh api --paginate` may concatenate multiple JSON arrays if >100 releases.
    decoder = json.JSONDecoder()
    text = proc.stdout.strip()
    releases: list[dict[str, Any]] = []
    idx = 0
    while idx < len(text):
        obj, end = decoder.raw_decode(text, idx)
        if isinstance(obj, list):
            releases.extend(obj)
        else:
            releases.append(obj)
        idx = end
        while idx < len(text) and text[idx].isspace():
            idx += 1
    return releases


def build_source(
    releases: list[dict[str, Any]],
    repo: str,
    min_os: str,
) -> dict[str, Any]:
    raw_base = f"https://raw.githubusercontent.com/{repo}/main"
    icon_url = f"{raw_base}/docs/share/sidestore/icon-1024.png"

    versions: list[dict[str, Any]] = []
    seen_versions: set[str] = set()

    for rel in releases:
        if rel.get("draft") or rel.get("prerelease"):
            continue
        tag = str(rel.get("tag_name") or "").strip()
        m = VERSION_RE.match(tag)
        if not m:
            continue
        version = m.group(1)
        if version in seen_versions:
            continue

        assets = rel.get("assets") or []
        ipa_assets = [
            a for a in assets if str(a.get("name") or "").endswith(".ipa")
        ]
        if not ipa_assets:
            continue

        preferred = next(
            (a for a in ipa_assets if a.get("name") == f"WiredDisplay-{version}.ipa"),
            ipa_assets[0],
        )
        download_url = str(preferred.get("browser_download_url") or "").strip()
        if not download_url:
            continue

        date = str(rel.get("published_at") or rel.get("created_at") or "").strip()
        size = int(preferred.get("size") or 0)
        notes = clean_release_notes(rel.get("body"), version)

        entry: dict[str, Any] = {
            "version": version,
            "date": date,
            "downloadURL": download_url,
            "minOSVersion": min_os,
            "localizedDescription": notes,
        }
        if size > 0:
            entry["size"] = size

        versions.append(entry)
        seen_versions.add(version)

    versions.sort(
        key=lambda v: version_sort_key(v["version"], v.get("date", "")),
        reverse=True,
    )

    return {
        "name": "WiredDisplay",
        "identifier": "dev.wireddisplay.source",
        "subtitle": "Your iPad as a wired display for your Mac",
        "description": (
            "Official release feed for WiredDisplay (iPad client). "
            "Compatible with SignRelay, AltStore, and SideStore."
        ),
        "iconURL": icon_url,
        "website": f"https://github.com/{repo}",
        "tintColor": "#0A84FF",
        "apps": [
            {
                "name": "WiredDisplay",
                "bundleIdentifier": BUNDLE_ID,
                "developerName": repo.split("/", 1)[0],
                "subtitle": "Your iPad as a wired display for your Mac",
                "localizedDescription": (
                    "Turn your iPad into a low-latency display for your Mac over USB-C "
                    "(or encrypted local Wi-Fi once paired), with audio, touch, Apple Pencil, "
                    "keyboard, trackpad, and Touch ID / Face ID unlock. "
                    f"Requires WiredDisplayHost on macOS from https://github.com/{repo}/releases."
                ),
                "iconURL": icon_url,
                "tintColor": "#0A84FF",
                "category": "utilities",
                "screenshotURLs": [
                    f"{raw_base}/docs/share/sidestore/ipad-1-waiting.png",
                    f"{raw_base}/docs/share/sidestore/ipad-2-controls.png",
                ],
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {
                        "NSMicrophoneUsageDescription": (
                            "WiredDisplay streams the iPad microphone to your Mac "
                            "when you turn microphone routing on."
                        )
                    },
                },
            }
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate WiredDisplay source.json")
    parser.add_argument(
        "--repo",
        default=os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO),
        help="GitHub repository in owner/name form (default: sibawono/WiredDisplay)",
    )
    parser.add_argument(
        "--releases-json",
        type=Path,
        help="Read GitHub Releases JSON from a local file instead of calling gh api",
    )
    parser.add_argument(
        "--min-os",
        help="Override minOSVersion (default: read from project.pbxproj or 17.0)",
    )
    parser.add_argument(
        "--output",
        type=Path,
        help="Write source.json to this path (default: stdout)",
    )
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    min_os = args.min_os or detect_min_os(repo_root)

    if args.releases_json:
        releases = json.loads(args.releases_json.read_text(encoding="utf-8"))
    else:
        releases = fetch_releases(args.repo)

    source = build_source(releases, repo=args.repo, min_os=min_os)
    versions = source["apps"][0]["versions"]
    if not versions:
        print("error: no published releases with .ipa assets found", file=sys.stderr)
        return 1

    rendered = json.dumps(source, indent=2, ensure_ascii=False) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
        print(
            f"wrote {args.output} ({len(versions)} versions, latest {versions[0]['version']})",
            file=sys.stderr,
        )
    else:
        sys.stdout.write(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
