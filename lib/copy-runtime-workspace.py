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
import re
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


def lockfile_key(line: str) -> str | None:
    stripped = line.strip()
    if ":" not in stripped:
        return None
    key, _, _ = stripped.partition(":")
    key = key.strip()
    if len(key) >= 2 and key[0] == key[-1] and key[0] in ("'", '"'):
        quote = key[0]
        key = key[1:-1]
        if quote == "'":
            key = key.replace("''", "'")
        else:
            key = key.replace('\\"', '"').replace("\\\\", "\\")
    return key


def strip_missing_dev_dependencies(out: str) -> dict[str, set[str]]:
    """Drop dev-only workspace links whose workspace package is absent.

    The runtime source carries only the production workspace subset. pnpm's
    frozen-lockfile workspace-link validation still checks devDependencies, so
    links to intentionally absent test-only packages must be removed from both
    the copied manifests and the copied lockfile.  Production dependencies,
    optional dependencies, peer dependencies and dev links to copied workspace
    packages are kept unchanged.
    """
    manifests: list[tuple[str, str, dict]] = []
    package_names: set[str] = set()
    for directory, dirnames, filenames in os.walk(out):
        if "node_modules" in dirnames:
            dirnames.remove("node_modules")
        if "package.json" not in filenames:
            continue
        path = os.path.join(directory, "package.json")
        manifest = load_manifest(path)
        name = manifest.get("name")
        if isinstance(name, str) and name:
            package_names.add(name)
        manifests.append((directory, path, manifest))

    removed_by_importer: dict[str, set[str]] = {}
    for directory, path, manifest in manifests:
        dev_dependencies = manifest.get("devDependencies")
        if not isinstance(dev_dependencies, dict):
            continue
        removed = {
            dependency
            for dependency, spec in dev_dependencies.items()
            if isinstance(dependency, str)
            and isinstance(spec, str)
            and spec.startswith("workspace:")
            and dependency not in package_names
        }
        if not removed:
            continue
        for dependency in removed:
            del dev_dependencies[dependency]
        if not dev_dependencies:
            del manifest["devDependencies"]
        os.chmod(path, os.stat(path).st_mode | 0o200)
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(manifest, handle, indent=2, ensure_ascii=False)
            handle.write("\n")
        relative = os.path.relpath(directory, out)
        importer = "." if relative == "." else relative
        removed_by_importer[importer] = removed
    return removed_by_importer


def strip_lockfile_dev_dependencies(
    text: str, removed_by_importer: dict[str, set[str]]
) -> str:
    """Remove the matching devDependency entries from lockfile importers."""
    lines = text.splitlines(keepends=True)
    result: list[str] = []
    in_importers = False
    index = 0
    while index < len(lines):
        line = lines[index]
        if not in_importers:
            result.append(line)
            if line.rstrip("\r\n") == "importers:":
                in_importers = True
            index += 1
            continue
        if line and not line[0].isspace() and not line.lstrip().startswith("#"):
            in_importers = False
            result.append(line)
            index += 1
            continue
        if not re.match(r"^  \S", line):
            result.append(line)
            index += 1
            continue

        header = line
        importer = lockfile_key(header)
        removed = removed_by_importer.get(importer, set()) if importer else set()
        block: list[str] = []
        index += 1
        while index < len(lines):
            candidate = lines[index]
            if candidate.strip() and len(candidate) - len(candidate.lstrip(" ")) <= 2:
                break
            block.append(candidate)
            index += 1

        kept: list[str] = []
        block_index = 0
        while block_index < len(block):
            block_line = block[block_index]
            if re.match(r"^ {4}devDependencies:", block_line):
                block_index += 1
                kept_entries: list[str] = []
                while block_index < len(block):
                    entry_line = block[block_index]
                    if not entry_line.strip():
                        break
                    indent = len(entry_line) - len(entry_line.lstrip(" "))
                    if indent <= 4:
                        break
                    if indent != 6:
                        kept_entries.append(entry_line)
                        block_index += 1
                        continue
                    dependency = lockfile_key(entry_line)
                    entry_lines = [entry_line]
                    block_index += 1
                    while block_index < len(block):
                        nested = block[block_index]
                        if nested.strip():
                            nested_indent = len(nested) - len(nested.lstrip(" "))
                            if nested_indent <= 6:
                                break
                        entry_lines.append(nested)
                        block_index += 1
                    if dependency not in removed:
                        kept_entries.extend(entry_lines)
                if kept_entries:
                    kept.append(block_line)
                    kept.extend(kept_entries)
                continue
            kept.append(block_line)
            block_index += 1

        has_fields = any(
            candidate.strip()
            and len(candidate) - len(candidate.lstrip(" ")) >= 4
            for candidate in kept
        )
        if has_fields:
            result.append(header)
            result.extend(kept)
        else:
            stripped = header.rstrip("\r\n")
            if re.match(r"^  \S.*:\s*$", stripped):
                newline = "\r\n" if header.endswith("\r\n") else "\n"
                result.append(stripped + " {}" + newline)
            else:
                result.append(header)
            result.extend(candidate for candidate in kept if not candidate.strip())
    return "".join(result)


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
    lockfile_path = os.path.join(out, "pnpm-lock.yaml")
    if os.path.exists(lockfile_path):
        removed_by_importer = strip_missing_dev_dependencies(out)
        with open(lockfile_path, encoding="utf-8") as handle:
            lockfile = handle.read()
        os.chmod(lockfile_path, os.stat(lockfile_path).st_mode | 0o200)
        with open(lockfile_path, "w", encoding="utf-8") as handle:
            handle.write(strip_lockfile_dev_dependencies(lockfile, removed_by_importer))
    else:
        strip_missing_dev_dependencies(out)
    patches = os.path.join(source, "patches")
    if os.path.isdir(patches):
        shutil.copytree(patches, os.path.join(out, "patches"), symlinks=True)

    print(
        f"dsh runtime source: copied {len(set(roots))} workspace roots "
        f"(root {root_name})"
    )


if __name__ == "__main__":
    main()
