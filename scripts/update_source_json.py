#!/usr/bin/env python3
"""Update AltStore / SideStore / Feather source JSON with a newly released IPA."""

from __future__ import annotations

import argparse
import json
from pathlib import Path


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Prepend or update a version entry in apps.json."
    )
    parser.add_argument("--source", required=True, type=Path, help="Path to apps.json")
    parser.add_argument("--bundle-id", required=True, help="CFBundleIdentifier")
    parser.add_argument("--version", required=True, help="CFBundleShortVersionString")
    parser.add_argument("--build-version", required=True, help="CFBundleVersion")
    parser.add_argument("--date", required=True, help="ISO-8601 release timestamp")
    parser.add_argument("--download-url", required=True, help="Direct HTTPS URL to IPA")
    parser.add_argument("--size", required=True, type=int, help="Exact IPA size in bytes")
    parser.add_argument("--min-os", default="18.0", help="MinimumOSVersion")
    parser.add_argument("--description", default="", help="Release notes string")
    parser.add_argument(
        "--description-file",
        type=Path,
        default=None,
        help="Optional path to a UTF-8 file containing release notes",
    )
    return parser.parse_args()


def load_description(args: argparse.Namespace) -> str:
    if args.description_file is not None and args.description_file.is_file():
        text = args.description_file.read_text(encoding="utf-8").strip()
        if text:
            return text
    text = args.description.strip()
    return text or f"Release {args.version} (build {args.build_version})."


def main() -> None:
    args = parse_args()
    data = json.loads(args.source.read_text(encoding="utf-8"))

    apps = data.setdefault("apps", [])
    target_app = next(
        (app for app in apps if app.get("bundleIdentifier") == args.bundle_id),
        None,
    )
    if target_app is None:
        raise SystemExit(
            f"Bundle identifier '{args.bundle_id}' not found in {args.source}"
        )

    new_entry = {
        "version": args.version,
        "buildVersion": str(args.build_version),
        "date": args.date,
        "localizedDescription": load_description(args),
        "downloadURL": args.download_url,
        "size": args.size,
        "minOSVersion": args.min_os,
    }

    existing_versions = target_app.get("versions", [])
    filtered_versions = [
        item
        for item in existing_versions
        if not (
            item.get("downloadURL") == new_entry["downloadURL"]
            or (
                item.get("version") == new_entry["version"]
                and str(item.get("buildVersion", "")) == new_entry["buildVersion"]
            )
        )
    ]

    target_app["versions"] = [new_entry, *filtered_versions]

    args.source.write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
