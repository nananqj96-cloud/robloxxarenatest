#!/usr/bin/env python3
"""
Simulates Rojo 7.7.1's project -> instance mapping, following the rules read
directly from rojo's source:

  src/snapshot_middleware/dir.rs        -> a directory is a Folder, unless
                                           init.meta.json ({className}) changes
                                           it, which requires the dir to be a
                                           Folder already
  src/snapshot_middleware/project.rs    -> $className + $path is an ERROR unless
                                           $path is a Folder
  src/snapshot_middleware/lua.rs        -> init.client.lua becomes the instance
                                           itself; other .client.lua are children
  docs/v7/sync-details                  -> *.meta.json attaches to a sibling

Exits non-zero and explains why if the project would be rejected or wrong.
"""

import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = os.path.join(ROOT, "default.project.json")

SERVICES = {
    "Workspace", "ReplicatedStorage", "ServerScriptService", "ServerStorage",
    "StarterGui", "StarterPack", "StarterPlayer", "Lighting", "SoundService",
    "ReplicatedFirst", "Chat", "TextChatService", "Teams", "Players",
}

# Containers that are also inferable by name under a parent.
NESTED_CONTAINERS = {
    ("StarterPlayer", "StarterPlayerScripts"),
    ("StarterPlayer", "StarterCharacterScripts"),
}

INIT_SCRIPTS = {
    "init.client.lua": "LocalScript", "init.client.luau": "LocalScript",
    "init.server.lua": "Script", "init.server.luau": "Script",
    "init.lua": "ModuleScript", "init.luau": "ModuleScript",
}

SCRIPT_SUFFIXES = [
    (".client.lua", "LocalScript"), (".client.luau", "LocalScript"),
    (".server.lua", "Script"), (".server.luau", "Script"),
    (".lua", "ModuleScript"), (".luau", "ModuleScript"),
]


class Node:
    def __init__(self, name, class_name, source=None):
        self.name = name
        self.class_name = class_name
        self.source = source
        self.children = []

    def add(self, child):
        self.children.append(child)
        return child

    def render(self, indent=0):
        lines = []
        is_service = self.class_name in SERVICES and indent == 0
        label = f"{self.name} ({self.class_name})"
        if self.source:
            label += f"  <- {self.source}"
        if is_service:
            lines.append(f"{'  ' * indent}{self.name}")
        else:
            lines.append(f"{'  ' * indent}{label}")
        for child in self.children:
            lines.extend(child.render(indent + 1))
        return lines


class RojoError(Exception):
    pass


def script_class_for(filename):
    for suffix, class_name in SCRIPT_SUFFIXES:
        if filename.endswith(suffix):
            return class_name
    return None


def read_meta(path, meta_name="init.meta.json"):
    meta_path = os.path.join(path, meta_name)
    if not os.path.isfile(meta_path):
        return {}
    with open(meta_path) as handle:
        try:
            return json.load(handle)
        except json.JSONDecodeError as error:
            raise RojoError(f"malformed {meta_name} in {path}: {error}")


def snapshot_dir(dir_path, name):
    """dir.rs::snapshot_dir_no_meta, then meta_file's apply_class_name."""
    entries = sorted(os.listdir(dir_path))

    # Which file (if any) consumes the directory itself?
    init_file = None
    for entry in entries:
        if entry in INIT_SCRIPTS:
            if init_file:
                raise RojoError(
                    f"{dir_path} contains both {init_file} and {entry}; "
                    "only one init script is allowed per directory"
                )
            init_file = entry

    # dir.rs then checks the meta file *only if* the dir became a Folder.
    meta = read_meta(dir_path, "init.meta.json")

    if init_file:
        class_name = INIT_SCRIPTS[init_file]
    else:
        class_name = "Folder"

    if init_file and meta.get("className"):
        # meta_file.rs: a directory that turned into a script is not a Folder,
        # and the meta file is ignored in that case (dir.rs applies meta to the
        # Folder snapshot only). Surface it as a warning-worthy error here.
        raise RojoError(
            f"{dir_path} has {init_file} AND init.meta.json className; "
            "the dir is already a "
            f"{class_name}, so className conflicts"
        )

    # Apply init.meta.json className.
    if meta.get("className"):
        if class_name != "Folder":
            raise RojoError(
                f"className in {dir_path}/init.meta.json can only be applied "
                f"when the directory would turn into a Folder, but it becomes "
                f"a {class_name}"
            )
        class_name = meta["className"]

    node = Node(name, class_name, source=os.path.join(
        os.path.relpath(dir_path, ROOT), init_file or ""
    ) if init_file else None)

    # Directory listing -> children (dir.rs)
    for entry in entries:
        full = os.path.join(dir_path, entry)

        if entry in INIT_SCRIPTS:
            continue                      # the directory itself
        if entry == "init.meta.json":
            continue                      # consumed as metadata
        if entry == "default.project.json":
            continue
        if entry.startswith("."):
            continue

        if os.path.isdir(full):
            child = snapshot_dir(full, entry)
        else:
            class_name = script_class_for(entry)
            if class_name:
                # Attach the sibling *.meta.json (sync-details: meta files)
                base = entry
                for suffix, _ in SCRIPT_SUFFIXES:
                    if entry.endswith(suffix):
                        base = entry[: -len(suffix)]
                        break
                child_name = base
                script_meta = read_meta(dir_path, f"{base}.meta.json")
                child = Node(child_name, class_name,
                             source=os.path.relpath(full, ROOT))
                if script_meta.get("className"):
                    child.class_name = script_meta["className"]
            else:
                # Unknown file types are not synced by Rojo
                continue

        node.add(child)

    return node


def snapshot_from_path(path, name):
    if os.path.isdir(path):
        return snapshot_dir(path, name)
    class_name = script_class_for(os.path.basename(path))
    if not class_name:
        raise RojoError(f"{path} cannot be turned into a Roblox Instance")
    return Node(name, class_name, source=os.path.relpath(path, ROOT))


def build_node(description, name, parent_class=None):
    """project.rs::project_node -> InstanceSnapshot"""
    path_node = description.get("$path")
    project_class = description.get("$className")

    snapshot = None
    class_from_path = None

    if path_node:
        full = os.path.join(ROOT, path_node)
        if not os.path.exists(full):
            raise RojoError(f'$path "{path_node}" for "{name}" does not exist')
        snapshot = snapshot_from_path(full, name)
        class_from_path = snapshot.class_name

    class_from_inference = None
    if project_class is None and class_from_path is None:
        if name in SERVICES or (parent_class, name) in NESTED_CONTAINERS:
            class_from_inference = name

    if project_class and class_from_path:
        if class_from_path != "Folder":
            # This is exactly rojo's bail! condition
            raise RojoError(
                f'ClassName for Instance "{name}" was specified in both the '
                f'project file (as "{project_class}") and from the filesystem '
                f'(as "{class_from_path}").\n'
                f"If $className and $path are both set, $path must refer to a Folder."
            )
        final_class = project_class
    elif class_from_path:
        final_class = class_from_path
    elif project_class:
        final_class = project_class
    elif class_from_inference:
        final_class = class_from_inference
    else:
        raise RojoError(f'cannot determine ClassName for "{name}"')

    if snapshot is None:
        snapshot = Node(name, final_class)
    else:
        snapshot.name = name
        snapshot.class_name = final_class

    # children declared inline in the project file
    for key, value in description.items():
        if key.startswith("$"):
            continue
        snapshot.add(build_node(value, key, final_class))

    return snapshot


def main():
    with open(PROJECT) as handle:
        project = json.load(handle)

    try:
        tree = project["tree"]
        instances = []
        for key, value in tree.items():
            if key.startswith("$"):
                continue
            instances.append(build_node(value, key))
    except RojoError as error:
        print("ROJO WOULD REJECT THIS PROJECT:\n")
        print(str(error))
        return 1

    print("Rojo would produce:\n")
    for instance in instances:
        print("\n".join(instance.render()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
