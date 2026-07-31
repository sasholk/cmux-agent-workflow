#!/usr/bin/env python3
"""Merge the agent-task fragment into cmux.json.

cmux.json is JSONC (JSON with comments), so jq cannot read it. This script
strips comments with a real tokenizer (URLs like https:// and paths inside
strings are preserved), merges only the keys we own, and writes valid JSON.

Existing user settings are kept. Existing agent-task wiring is left alone
unless --force is passed. Comments in the original file are lost by design,
which is why install.sh always makes a timestamped backup first.

Usage: apply-config.py CONFIG FRAGMENT LAUNCHER_PATH [--force]
       apply-config.py CONFIG FRAGMENT --plain      deep-merge any fragment as-is
Exit codes: 0 changed, 3 already configured (no write), 1 error.
"""
import json
import os
import sys

SCHEMA = "https://raw.githubusercontent.com/manaflow-ai/cmux/main/web/data/cmux.schema.json"


def strip_jsonc(text: str) -> str:
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def drop_trailing_commas(text: str) -> str:
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if c == ",":
            j = i + 1
            while j < n and text[j] in " \t\r\n":
                j += 1
            if j < n and text[j] in "}]":
                i += 1
                continue
        out.append(c)
        i += 1
    return "".join(out)


def deep_merge(base: dict, overlay: dict) -> dict:
    for key, value in overlay.items():
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            deep_merge(base[key], value)
        else:
            base[key] = value
    return base


def load_config(config_path: str):
    if not os.path.exists(config_path):
        return {"$schema": SCHEMA, "schemaVersion": 1}
    raw = open(config_path, encoding="utf-8").read()
    config = json.loads(drop_trailing_commas(strip_jsonc(raw)))
    if not isinstance(config, dict):
        raise ValueError(f"{config_path} is not a JSON object")
    return config


def write_config(config_path: str, config: dict) -> None:
    with open(config_path, "w", encoding="utf-8") as handle:
        json.dump(config, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def main() -> int:
    args = sys.argv[1:]
    if "--plain" in args:
        rest = [a for a in args if a != "--plain"]
        if len(rest) != 2:
            print(__doc__, file=sys.stderr)
            return 1
        config_path, fragment_path = rest
        try:
            config = load_config(config_path)
        except (json.JSONDecodeError, ValueError) as exc:
            print(f"cannot parse {config_path}: {exc}", file=sys.stderr)
            return 1
        fragment = json.load(open(fragment_path))
        before = json.dumps(config, sort_keys=True)
        deep_merge(config, fragment)
        if json.dumps(config, sort_keys=True) == before:
            return 3
        write_config(config_path, config)
        return 0

    if len(args) < 3:
        print(__doc__, file=sys.stderr)
        return 1
    config_path, fragment_path, launcher = args[0], args[1], args[2]
    force = "--force" in args[3:]

    fragment = json.loads(json.dumps(json.load(open(fragment_path))).replace("__LAUNCHER__", launcher))

    if os.path.exists(config_path):
        raw = open(config_path, encoding="utf-8").read()
        try:
            config = json.loads(drop_trailing_commas(strip_jsonc(raw)))
        except json.JSONDecodeError as exc:
            print(f"cannot parse {config_path} as JSONC: {exc}", file=sys.stderr)
            return 1
        if not isinstance(config, dict):
            print(f"{config_path} is not a JSON object", file=sys.stderr)
            return 1
    else:
        config = {"$schema": SCHEMA, "schemaVersion": 1}

    actions = config.setdefault("actions", {})
    commands = config.setdefault("commands", [])
    if not isinstance(commands, list):
        print("config.commands is not an array", file=sys.stderr)
        return 1

    have_action = "agent-task" in actions
    have_command = any(isinstance(c, dict) and c.get("name") == "Agent Task Bootstrap" for c in commands)
    wired = have_action and have_command
    if wired and not force:
        current = ""
        for c in commands:
            if isinstance(c, dict) and c.get("name") == "Agent Task Bootstrap":
                current = (
                    c.get("workspace", {})
                    .get("layout", {})
                    .get("pane", {})
                    .get("surfaces", [{}])[0]
                    .get("command", "")
                )
        expected = f"{launcher} bootstrap"
        if current == expected:
            return 3
        print(f"rewiring launcher path\n  was: {current}\n  now: {expected}")

    actions["agent-task"] = fragment["actions"]["agent-task"]
    new_command = fragment["commands"][0]
    commands = [c for c in commands if not (isinstance(c, dict) and c.get("name") == new_command["name"])]
    commands.append(new_command)
    config["commands"] = commands

    ui = config.setdefault("ui", {})
    new_ws = ui.setdefault("newWorkspace", {})
    existing_action = new_ws.get("action")
    if existing_action in (None, "agent-task"):
        new_ws["action"] = "agent-task"
    else:
        print(f"NOTE ui.newWorkspace.action is '{existing_action}' — left untouched; ⌘N will not open Agent Task")

    config.setdefault("$schema", SCHEMA)
    config.setdefault("schemaVersion", 1)

    with open(config_path, "w", encoding="utf-8") as handle:
        json.dump(config, handle, indent=2, ensure_ascii=False)
        handle.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
