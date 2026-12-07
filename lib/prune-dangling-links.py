#!/usr/bin/env python3
"""Prune broken package-local pnpm links without hiding missing runtime deps.

The dsh workspace contains package-local node_modules views copied from the
development tree.  Some of their links point at test-support, dev, or optional
peer packages outside the production closure.  A broken link is not usable at
runtime, but a broken link to a dependency declared by the owning package is a
real closure error.  Remove only the former and fail on the latter.
"""

import argparse
import json
import os
import sys


def fail(message: str) -> None:
    print(f"dsh dangling-link check: {message}", file=sys.stderr)
    raise SystemExit(1)


def package_name_from_link(path: str, root: str) -> str | None:
    relative = os.path.relpath(path, root)
    parts = relative.split(os.sep)
    try:
        index = parts.index("node_modules")
    except ValueError:
        return None
    tail = parts[index + 1 :]
    if not tail:
        return None
    if tail[0].startswith("@") and len(tail) >= 2:
        return f"{tail[0]}/{tail[1]}"
    return tail[0]


def owner_manifest(path: str, root: str, cache: dict[str, dict | None]) -> dict | None:
    directory = os.path.dirname(path)
    while directory.startswith(root):
        if directory not in cache:
            manifest_path = os.path.join(directory, "package.json")
            try:
                with open(manifest_path, encoding="utf-8") as handle:
                    value = json.load(handle)
            except (OSError, ValueError):
                value = None
            cache[directory] = value if isinstance(value, dict) else None
        if cache[directory] is not None:
            return cache[directory]
        parent = os.path.dirname(directory)
        if parent == directory:
            break
        directory = parent
    return None


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    args = parser.parse_args()

    root = os.path.realpath(args.root)
    manifests: dict[str, dict | None] = {}
    removed = 0
    for directory, dirnames, filenames in os.walk(root):
        for name in dirnames + filenames:
            path = os.path.join(directory, name)
            if not os.path.islink(path) or os.path.exists(path):
                continue
            package = package_name_from_link(path, root)
            manifest = owner_manifest(path, root, manifests)
            dependencies = manifest.get("dependencies") if manifest else None
            if isinstance(dependencies, dict) and package in dependencies:
                fail(
                    f"declared dependency {package} has a broken link at "
                    f"{os.path.relpath(path, root)}"
                )
            os.unlink(path)
            removed += 1
            print(f"dsh dangling-link check: removed {os.path.relpath(path, root)}")
    print(f"dsh dangling-link check: removed {removed} dangling link(s)")


if __name__ == "__main__":
    main()
