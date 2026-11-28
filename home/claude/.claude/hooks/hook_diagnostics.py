"""Which type-check diagnostics the PostToolUse hooks show Claude.

A project-wide checker run lists every diagnostic in the project, and
in a busy repo most are standing ones in files the edit did not touch.
pyright-check.py shows Claude the diagnostics in the edited file,
plus any in other files that the previous run in the same project did
not have (a caller the edit just broke).

Each hook keeps its previous run's keys in one small JSON file per
project root, named by a hash of the root and replaced atomically
(a temporary file, then os.replace). Hooks running at once in other
projects never touch it, and a reader never sees half a file. Two
runs at once in the same root can both report a new diagnostic, but
neither loses one.
"""
from __future__ import annotations

import collections
import contextlib
import hashlib
import json
import os
import tempfile
from pathlib import Path
from typing import NamedTuple


class Diagnostic(NamedTuple):
    file: Path
    line: int
    severity: str
    rule: str
    message: str


def standing_key(diag: Diagnostic) -> str:
    """Identity of a diagnostic from one run to the next.

    The line is left out, so an edit above a standing diagnostic does
    not make it look new.
    """
    return f"{diag.file}\t{diag.rule}\t{diag.message}"


def diagnostics_to_show(
    diags: list[Diagnostic],
    *,
    edited: Path,
    previous_keys: list[str] | None,
    ignored_rules: frozenset[str] = frozenset(),
) -> list[Diagnostic]:
    """The edited file's diagnostics, then the new ones elsewhere.

    A diagnostic in another file is new when its key occurs more often
    now than in `previous_keys`. With no previous run (None), nothing
    elsewhere counts as new. Rules in `ignored_rules` are dropped.
    """
    unclaimed = collections.Counter(previous_keys or [])
    here: list[Diagnostic] = []
    new_elsewhere: list[Diagnostic] = []
    for diag in diags:
        if diag.rule in ignored_rules:
            continue
        if diag.file == edited:
            here.append(diag)
            continue
        key = standing_key(diag)
        if unclaimed[key] > 0:
            unclaimed[key] -= 1
        elif previous_keys is not None:
            new_elsewhere.append(diag)
    return here + new_elsewhere


def others_unchecked(
    diags: list[Diagnostic],
    *,
    edited: Path,
    previous_keys: list[str] | None,
    ignored_rules: frozenset[str] = frozenset(),
) -> bool:
    """Whether other files have issues no earlier run can vouch for.

    True only on a project's first recorded run (`previous_keys` is
    None): a caller the edit broke would be among those diagnostics,
    and diagnostics_to_show cannot tell it from a standing one.
    """
    return previous_keys is None and any(
        diag.file != edited and diag.rule not in ignored_rules
        for diag in diags
    )


def report_text(
    diags: list[Diagnostic],
    *,
    tool: str,
    edited: Path,
    root: Path,
    limit: int,
    first_run: bool = False,
) -> str:
    """Lines for Claude: a header, then up to `limit` diagnostics.

    With `first_run`, the header says other files were not compared.
    """
    if first_run:
        scope = (
            "that file only: this is the first run in this project, so "
            "new issues in other files cannot yet be told from standing "
            "ones"
        )
    else:
        scope = (
            "that file, plus any new in other files; standing issues "
            "elsewhere are left out"
        )
    rel_edited = os.path.relpath(edited, root)
    header = f"{tool}: {len(diags)} issue(s) after editing {rel_edited}"
    lines = [f"{header} ({scope})"]
    for diag in diags[:limit]:
        rel = os.path.relpath(diag.file, root)
        suffix = f" ({diag.rule})" if diag.rule else ""
        lines.append(
            f"  [{diag.severity}] {rel}:{diag.line}  {diag.message}{suffix}"
        )
    if len(diags) > limit:
        lines.append(f"  ... {len(diags) - limit} more")
    return "\n".join(lines)


def baseline_path(baseline_dir: Path, root: Path) -> Path:
    """The file in `baseline_dir` that holds `root`'s previous run."""
    digest = hashlib.sha256(str(root).encode()).hexdigest()[:16]
    return baseline_dir / f"{digest}.json"


def replace_baseline(
    baseline_dir: Path, *, root: Path, keys: list[str]
) -> list[str] | None:
    """Store this run's keys for `root`; return the previous run's.

    None means no earlier run in `root` was recorded (or its file is
    unreadable, or names another root).
    """
    path = baseline_path(baseline_dir, root)
    previous = stored_keys(path, root=root)
    write_atomically(path, json.dumps({"root": str(root), "keys": keys}))
    return previous


def stored_keys(path: Path, *, root: Path) -> list[str] | None:
    """The keys in a baseline file, if it is readable and for `root`."""
    try:
        stored = json.loads(path.read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(stored, dict) or stored.get("root") != str(root):
        return None
    keys = stored.get("keys")
    return keys if isinstance(keys, list) else None


def write_atomically(path: Path, text: str) -> None:
    """Replace `path` with `text`; a reader sees the old or the new.

    Errors are swallowed: a hook must not fail over its cache, and a
    missing baseline only makes the next run a first run.
    """
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    except OSError:
        return
    try:
        with os.fdopen(fd, "w") as handle:
            handle.write(text)
        os.replace(tmp, path)
    except OSError:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
