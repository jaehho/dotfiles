#!/usr/bin/env python3
"""PostToolUse hook: run pyright on Python edits, report to Claude.

Reads tool-input JSON from stdin (Claude Code hook contract). If the
edited file is Python and the project has pyright configured, runs
pyright on the project root, so a caller the edit broke is still found,
but shows Claude only the diagnostics in the edited file plus any in
other files that the previous run did not have (hook_diagnostics.py).
On a project's first run, the report says other files were not
compared. reportMissingModuleSource (a stub without its package: the
environment, not the edit) is dropped. Findings go back as
additionalContext with exit 0, which informs without blocking. Hints
catch unused-symbol issues that nvim LSP shows but the CLI summary
suppresses. Silent on clean runs or when pyright doesn't apply.

A hash-based cache at $XDG_CACHE_HOME/claude-hooks/pyright-cache.json
(default ~/.cache) skips redundant runs when the project state hasn't
changed since the last clean run; pyright-baseline/ next to it holds
the previous run's diagnostics, one file per project root.
"""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

from hook_common import context_json
from hook_diagnostics import (
    Diagnostic,
    diagnostics_to_show,
    others_unchecked,
    replace_baseline,
    report_text,
    standing_key,
)

MAX_DIAGS = 30
TIMEOUT_S = 30
PYRIGHT_BIN = "pyright"
CACHE_DIR = Path(
    os.environ.get("XDG_CACHE_HOME", str(Path.home() / ".cache"))
) / "claude-hooks"
CACHE_FILE = CACHE_DIR / "pyright-cache.json"
BASELINE_DIR = CACHE_DIR / "pyright-baseline"
REPORTED = frozenset({"error", "warning", "information", "hint"})
ENVIRONMENT_RULES = frozenset({"reportMissingModuleSource"})


def project_root(start: Path) -> Path | None:
    """Walk up from `start` looking for a project with pyright config."""
    for parent in [start, *start.parents]:
        pyproject = parent / "pyproject.toml"
        if pyproject.exists():
            try:
                if "[tool.pyright]" in pyproject.read_text():
                    return parent
            except OSError:
                pass
        if (parent / "pyrightconfig.json").exists():
            return parent
    return None


def fingerprint(root: Path) -> str:
    """Hash of all .py/.pyi mtimes + pyright config + tool version."""
    h = hashlib.sha256()
    try:
        result = subprocess.run(
            [PYRIGHT_BIN, "--version"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        h.update(result.stdout.encode())
    except (FileNotFoundError, subprocess.TimeoutExpired):
        pass

    for sub in sorted(root.rglob("*")):
        if not sub.is_file():
            continue
        name = sub.name
        if not (name.endswith((".py", ".pyi")) or name in ("pyproject.toml", "pyrightconfig.json")):
            continue
        if ".venv" in sub.parts or "node_modules" in sub.parts or ".git" in sub.parts:
            continue
        try:
            st = sub.stat()
            h.update(f"{sub}:{st.st_mtime_ns}:{st.st_size}".encode())
        except OSError:
            continue
    return h.hexdigest()


def load_cache() -> dict[str, str]:
    try:
        return json.loads(CACHE_FILE.read_text())
    except (OSError, json.JSONDecodeError):
        return {}


def save_cache(cache: dict[str, str]) -> None:
    try:
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        CACHE_FILE.write_text(json.dumps(cache))
    except OSError:
        pass


def pyright_diagnostics(
    report: dict, *, severities: frozenset[str] = REPORTED
) -> list[Diagnostic]:
    """The diagnostics in pyright's --outputjson report."""
    return [
        Diagnostic(
            file=Path(d["file"]),
            line=d["range"]["start"]["line"] + 1,
            severity=d.get("severity", "error"),
            rule=d.get("rule", ""),
            message=d["message"].split("\n", 1)[0],
        )
        for d in report.get("generalDiagnostics", [])
        if d.get("severity") in severities
    ]


def main() -> int:
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        return 0

    tool_input = payload.get("tool_input") or {}
    file_path = tool_input.get("file_path") or ""
    if not file_path.endswith((".py", ".pyi")):
        return 0

    edited = Path(file_path).resolve()
    root = project_root(edited.parent)
    if root is None:
        return 0

    cache = load_cache()
    fp = fingerprint(root)
    if cache.get(str(root)) == fp:
        return 0

    try:
        result = subprocess.run(
            [PYRIGHT_BIN, "--outputjson"],
            capture_output=True,
            text=True,
            cwd=root,
            timeout=TIMEOUT_S,
            check=False,
        )
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return 0

    try:
        report = json.loads(result.stdout)
    except json.JSONDecodeError:
        return 0

    every = pyright_diagnostics(report)
    previous = replace_baseline(
        BASELINE_DIR, root=root, keys=[standing_key(d) for d in every]
    )
    if not every:
        cache[str(root)] = fp
        save_cache(cache)
        return 0

    shown = diagnostics_to_show(
        every,
        edited=edited,
        previous_keys=previous,
        ignored_rules=ENVIRONMENT_RULES,
    )
    first_run = others_unchecked(
        every,
        edited=edited,
        previous_keys=previous,
        ignored_rules=ENVIRONMENT_RULES,
    )
    if shown or first_run:
        print(context_json(report_text(
            shown,
            tool="pyright",
            edited=edited,
            root=root,
            limit=MAX_DIAGS,
            first_run=first_run,
        )))
    return 0


if __name__ == "__main__":
    sys.exit(main())
