#!/usr/bin/env python3
"""Copy the dsh workspace subset needed by the core dsh runtime.

The published `@deepseek-ai/dsh` package reaches a specific subset of the
workspace packages through its production dependency graph.  This script
computes that subset from the built workspace and copies only those package
roots, plus the native system workspace and the package-manager metadata needed
to install their production dependencies.

It deliberately excludes on-demand bundles, test-only packages, scripts,
fixtures and build metadata.
"""

import argparse
import json
import os
import shutil
import sys


def fail(message: str) -> None:
    print(f"dsh runtime source: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_manifest(path: str) -> dict:
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}




def ignore_build_data(directory: str, names: list[str]) -> list[str]:
    if "node_modules" in directory.split(os.sep):
        return []
    ignored = [name for name in names if name in {"test", "tests", "__tests__", "fixtures", "stress-tests"}]
    ignored.extend(
        name
        for name in names
        if name == "tsconfig.json" or name.endswith(".tsbuildinfo")
    )
    return ignored


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    source = os.path.realpath(args.source)
    out = os.path.realpath(args.out)
    os.makedirs(out, exist_ok=True)

    manifests: dict[str, tuple[dict, str]] = {}
    for directory, dirnames, filenames in os.walk(source):
        if "node_modules" in dirnames:
            dirnames.remove("node_modules")
        if "package.json" not in filenames:
            continue
        path = os.path.join(directory, "package.json")
        manifest = load_manifest(path)
        name = manifest.get("name")
        if isinstance(name, str) and name:
            manifests[name] = (manifest, directory)

    cli_path = os.path.join(source, "apps", "cli", "package.json")
    cli = load_manifest(cli_path)
    root_name = cli.get("name")
    if not isinstance(root_name, str) or not root_name:
        fail("apps/cli/package.json has no package name")

    reachable: set[str] = set()
    queue = [root_name]
    while queue:
        name = queue.pop()
        if name in reachable:
            continue
        reachable.add(name)
        manifest = manifests.get(name, ({}, ""))[0]
        for field in ("dependencies", "optionalDependencies", "peerDependencies"):
            dependencies = manifest.get(field)
            if not isinstance(dependencies, dict):
                continue
            for dependency in dependencies:
                if isinstance(dependency, str) and dependency in manifests and dependency not in reachable:
                    queue.append(dependency)

    roots = [path for name, (_, path) in manifests.items() if name in reachable]
    # The native workspace package is resolved by the dsh runtime even when it
    # is not a manifest dependency; keep the host-independent workspace root.
    native = os.path.join(source, "native", "system")
    if os.path.isdir(native):
        roots.append(native)

    for root in sorted(set(roots)):
        relative = os.path.relpath(root, source)
        destination = os.path.join(out, relative)
        if os.path.exists(destination):
            continue
        os.makedirs(os.path.dirname(destination), exist_ok=True)
        shutil.copytree(root, destination, symlinks=True, ignore=ignore_build_data)

    for relative in ("package.json", "pnpm-lock.yaml", "pnpm-workspace.yaml"):
        source_path = os.path.join(source, relative)
        if os.path.exists(source_path):
            shutil.copy2(source_path, os.path.join(out, relative))
    patches = os.path.join(source, "patches")
    if os.path.isdir(patches):
        shutil.copytree(patches, os.path.join(out, "patches"), symlinks=True)

    print(
        f"dsh runtime source: copied {len(set(roots))} workspace roots "
        f"(root {root_name})"
    )


if __name__ == "__main__":
    main()
