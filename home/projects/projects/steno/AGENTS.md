# steno

README.md covers install, use and how it works; PRODUCT.md is the design brief for the GTK window (impeccable) and its promises (recording state always visible, guidance pulled, never pushed).

- GUI checks run only the way `tests/test_sidebar_menu.py` runs them (`start_broadway` and `TestOnBroadway`): GTK Broadway with `WAYLAND_DISPLAY` and `DISPLAY` unset, never the real display, where a window steals focus. Keep `~/.local/bin/asst` off `PATH` in them, so a check cannot file into real lists.
- **Archive privacy (`~/.local/share/steno/sessions/`):** open only the session and lines a task actually needs; prefer counts, offsets, dB, or line numbers over verbatim quotes (use the shortest quote when needed as evidence), and never screenshot the archive window.
