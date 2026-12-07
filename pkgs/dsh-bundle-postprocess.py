#!/usr/bin/env python3
"""Post-process a pnpm deploy for an on-demand dsh bundle.

pnpm deploy represents workspace dependencies as copies under a synthetic
``file+++...`` virtual-store directory.  Those copies are core dsh packages
already provided by the core dsh store path.  Replace every such symlink with
a direct link to the core store path, then remove the copies.  External
provider packages remain inside the bundle package.
"""

import argparse
import json
import os
import shutil
import sys
from typing import NoReturn


def die(message: str) -> NoReturn:
    print(f"dsh bundle: {message}", file=sys.stderr)
    raise SystemExit(1)


def package_name(path: str) -> str:
    manifest = os.path.join(path, "package.json")
    try:
        with open(manifest, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return ""
    name = data.get("name")
    return name if isinstance(name, str) else ""


def read_index(core: str) -> dict[str, str]:
    index = os.path.join(core, "share", "dsh-nix", "bundles.tsv")
    result: dict[str, str] = {}
    if not os.path.exists(index):
        die(f"core bundle index missing at {index}")
    with open(index, encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if not line:
                continue
            name, separator, path = line.partition("\t")
            if separator and name not in result:
                result[name] = path
    return result


def is_deployed_workspace_entry(path: str) -> bool:
    return "file+++" in path


def replace_deployed_core_symlinks(out: str, core_index: dict[str, str]) -> None:
    for directory, dirnames, filenames in os.walk(out):
        for name in dirnames + filenames:
            candidate = os.path.join(directory, name)
            if not os.path.islink(candidate):
                continue
            target = os.path.realpath(candidate)
            if not is_deployed_workspace_entry(target):
                continue
            dep_name = package_name(target)
            core_root = core_index.get(dep_name)
            if core_root is None:
                die(f"workspace dependency {dep_name or target} has no core package root")
            os.unlink(candidate)
            os.symlink(core_root, candidate)


def remove_workspace_copies(out: str) -> None:
    virtual_store = os.path.join(out, "node_modules", ".pnpm")
    if not os.path.isdir(virtual_store):
        return
    for entry in os.listdir(virtual_store):
        candidate = os.path.join(virtual_store, entry)
        if os.path.isdir(candidate) and not os.path.islink(candidate) and is_deployed_workspace_entry(entry):
            shutil.rmtree(candidate)
    for path in (
        os.path.join(out, "node_modules", ".modules.yaml"),
        os.path.join(out, "node_modules", ".pnpm-workspace-state-v1.json"),
        os.path.join(out, "pnpm-lock.yaml"),
    ):
        if os.path.exists(path):
            os.unlink(path)
    # Remove dangling workspace-package links left in .pnpm/node_modules.
    for directory, dirnames, filenames in os.walk(virtual_store):
        for name in dirnames + filenames:
            candidate = os.path.join(directory, name)
            if os.path.islink(candidate) and not os.path.exists(candidate):
                os.unlink(candidate)



def add_source_core_links(out: str, workspace: str, package_path: str, core_index: dict[str, str]) -> None:
    source_modules = os.path.join(workspace, package_path, "node_modules")
    if not os.path.isdir(source_modules):
        return
    candidates: list[str] = []
    for entry in os.scandir(source_modules):
        if entry.is_symlink():
            candidates.append(entry.path)
        elif entry.is_dir() and entry.name.startswith("@"):
            for child in os.scandir(entry.path):
                if child.is_symlink():
                    candidates.append(child.path)
    for candidate in candidates:
        target = os.path.realpath(candidate)
        name = package_name(target)
        core_root = core_index.get(name)
        if core_root is None:
            continue
        relative = os.path.relpath(candidate, source_modules)
        destination = os.path.join(out, "node_modules", relative)
        if os.path.lexists(destination):
            continue
        os.makedirs(os.path.dirname(destination), exist_ok=True)
        os.symlink(core_root, destination)
def add_extra(out: str, workspace: str, relative: str) -> None:
    source = os.path.join(workspace, relative)
    if not os.path.isdir(source):
        die(f"extra provider path not found: {relative}")
    name = package_name(source)
    if not name:
        die(f"extra provider path has no package name: {relative}")
    destination = os.path.join(out, "node_modules", name)
    if os.path.exists(destination):
        return
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    shutil.copytree(source, destination, symlinks=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--core", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--package", required=True)
    parser.add_argument("--extra", action="append", default=[])
    args = parser.parse_args()

    workspace = os.path.realpath(args.build)
    core_index = read_index(args.core)
    replace_deployed_core_symlinks(args.out, core_index)
    remove_workspace_copies(args.out)
    add_source_core_links(args.out, workspace, args.package, core_index)
    for extra in args.extra:
        add_extra(args.out, workspace, extra)

    # The bundle must not retain a pnpm-deployed workspace copy or a link
    # back into the build workspace.
    for directory, dirnames, filenames in os.walk(args.out):
        for name in dirnames + filenames:
            candidate = os.path.join(directory, name)
            if is_deployed_workspace_entry(candidate) or (
                os.path.islink(candidate) and is_deployed_workspace_entry(os.path.realpath(candidate))
            ):
                die(f"remaining deployed workspace reference: {candidate}")
            if os.path.islink(candidate):
                target = os.path.realpath(candidate)
                if target == workspace or target.startswith(workspace + os.sep):
                    die(f"bundle link points into the build workspace: {candidate} -> {target}")
    print(f"dsh bundle: prepared {package_name(args.out) or args.package}")


if __name__ == "__main__":
    main()
