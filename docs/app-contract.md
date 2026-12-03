# Desktop app contract

What the apps in `~/projects` share at their edges, so they work together and a new one starts from known answers. It applies in full to steno, asst, wallhelper, battery-log and reel, and to keylog, aw-watchers and dash where a section fits. It covers behavior at the boundaries: names, how apps call each other, running in the background, install, and dev safety. Each app picks its own language and toolkit.

An app that departs from a rule here has a gap. Track it as an issue in that app and close the gaps one app at a time. When a rule changes, change it here and open an issue in each app it leaves behind.

Owned elsewhere: `packaging/PKGBUILD`, an app's production `.venv`, root docs and issues are in `~/.agents/AGENTS.md`. Desktop integration (hyprland.lua, the Quickshell bar, units) lives in dotfiles (`~/dotfiles/AGENTS.md`). How to test a GUI without taking the screen is the `gui-testing` skill.

## Names

- App ID: `dev.jaeho.<Name>` (`dev.jaeho.Steno`, `dev.jaeho.Asst`, `dev.jaeho.Wallhelper`). The desktop entry, the D-Bus name and the window class key on it, so an existing ID is never renamed, the lowercase Tauri ones (`dev.jaeho.battery-log`, `dev.jaeho.reel`) included.
- Commands: the repo name, lowercase. A daemon is `<name>d` (`asstd`, `battery-logd`, `keylogd`). A GTK client beside a Rust CLI is `<name>-gtk`.
- Environment variables start with `<NAME>_` (`STENO_`, `ASST_`, `BATTERY_LOG_`).
- Paths follow XDG, one folder per app named for the command: settings in `$XDG_CONFIG_HOME/<name>/`, the app's own databases and logs in `$XDG_STATE_HOME/<name>/`, the user's content in `$XDG_DATA_HOME/<name>/` (steno's sessions), per-login files in `$XDG_RUNTIME_DIR/<name>/` (asst's tray icons). Secrets go in the Secret Service (asst) or a `.env` in the config folder (steno).

## Between apps

- **One owner per piece of state.** Another app goes through the owner's interface, never its files or database. steno does not touch asst's cache, and asst does not watch steno's `todos.json`.
- **Calls go through the owner's CLI with `--json`.** The CLI works with no window open, can be faked in a test and switched off, and leaves the owner free to change its D-Bus API.
- **The `--json` output is a public API.** A field a consumer reads is only ever added, never renamed, removed or retyped. To change one, add the new field, move every consumer, then drop the old one.
- **The owner pins what consumers read.** The owner keeps a sample output for each command a consumer calls and a test that checks its fields. The consumer's fake is built from that sample, not from a shape the consumer wrote itself.
- **Filing is idempotent.** A record one app files in another carries a source key `<app>:<id>` (`asst add --source steno:<session>/<key>`), and filing again with the same key returns the same record. The filer keeps the owner's ID; when the two disagree, the owner is right.
- **Changes are announced.** An owner with a daemon emits a `Changed` D-Bus signal, with no arguments, after its state changes (asstd: `Changed` on interface `dev.jaeho.Asst1`, bus name `dev.jaeho.Asst.Daemon`). A consumer re-reads through the CLI when it fires, folding a burst into one read, and polls only as a fallback while its view is on screen.
- **A missing or slow owner degrades the consumer, never breaks it.** With the owner's command not on `PATH`, the consumer goes on with its own copy. Every call has a timeout. A partial answer (one of two reads failed) is no answer, and never clears local state.
- **A kill switch guards real data.** A consumer that writes into another app's data honours `<NAME>_NO_<OWNER>` (`STENO_NO_ASST`). Any non-empty value, `0` included, turns those writes off, so a scratch run cannot reach real lists.
- **Opening another app's object** calls a GApplication action on its app ID through `org.freedesktop.Application.ActivateAction` (asst's `open-task` with a task href, steno's `open-session` with a session name), passing the activation token so the window may take focus. A D-Bus service file lets the bus start the app when it is not running. The consumer never starts the owner itself: whether a call may start it is the owner's choice, made by shipping that file (steno ships none, since a running steno listens for meetings). The CLI wraps it (`asst open ID`, `steno show`).

Links today:

| Consumer | Owner | What it calls | Consumer code |
|---|---|---|---|
| steno | asst | `add --literal --source --list --due --note`, `ls`, `completed -n`, `show`, `done`, `reopen`, `edit --list`, `edit --title`, `rm`, `lists`, `open`; the `Changed` signal | `steno/src/steno/asstlink.py` |
| asst | steno | `open-session` with a meeting's folder name, through `ActivateAction`; Open meeting shows only while `steno` is on `PATH` | `asst/crates/asst-gtk/src/steno.rs` |
| dash | asst | `today` | `dash/bin/dash-data` |
| asst | ActivityWatch | `/api/0/buckets`, `/api/0/query` on port 5600, buckets that aw-watchers fills | `asst/crates/asst-core/src/track.rs` |
| dotfiles (idle suspend) | steno | `bar --once`: `class`, `manual` | `dotfiles/home/hypr/.local/bin/hypr-suspend-ok` |

## Where features live

- **A feature lives where the user sees it:** the window, the tray, the bar or a notification. The CLI is for setup, migration, batch jobs and other apps; a capability that exists only as a subcommand does not exist for the user (steno). A CLI action that changes what an open window shows makes the window show it (steno's `realign` once left the old transcript on screen).

## In the background

- **The window is a view.** Work that has to keep going (listening, sync, reminders, sampling) lives in a daemon or in the app process held without a window, so closing the window loses nothing.
- **`--background`** starts the app with no window. Start at login is a switch in the app and a CLI command, and it writes one XDG autostart entry. A line in the compositor's config that runs `<command> --background` counts as on: the app reports it and leaves it for the user to remove. On this machine those lines are in dotfiles' `hyprland.lua`.
- **Tray:** a StatusNotifierItem. Left click brings up the window, middle click does the app's main action (steno records, asst opens quick add), right click opens the menu, which ends with Quit. Its `IconThemePath` is a folder with an `index.theme` (asst writes one to `$XDG_RUNTIME_DIR/asst/icons`, steno ships one in its package); hosts that search it as a theme need the index, and the bar (`home/hypr/.config/quickshell/bar/TrayIcon.qml`) looks the icon up file by file under `hicolor/scalable/<context>/`.
- **Closing** hides the window while a tray icon or a bar module shows the app is still running, and quits otherwise, so the app never runs with nothing to click. Ctrl+Q quits. When quitting stops something the user counts on (steno's listener), it asks first and says what stops.
- **Bar module:** `<name> bar` streams JSON in waybar's custom-module format, one line per change, with `text`, `tooltip` and a `class` per state (asst: `overdue`, `due`, `clear`, `offline`, `error`). The bar shows no app modules today; one would be a component in dotfiles' `home/hypr/.config/quickshell/bar/` that reads this stream.
- **Notifications** carry their actions as buttons, and a click opens what the notification is about through the app action above.

## Window keys

- Ctrl+W closes the window (the app keeps running, as above), Ctrl+Q quits, Ctrl+F searches in an app with a search, and Ctrl+? shows every shortcut. These work from a text field too.
- Single-letter keys (asst's `j`, `k`, `x`) act only while focus is outside a text field. Where they are on, `?` also shows every shortcut.
- A new shortcut starts from vim's key where one fits (`/` search, `n`/`N` next and previous match, `Esc` to clear), not a browser or desktop convention (steno's search once got `F3`), with a `Ctrl+` variant for use from a text field.

## Install and run

- Every app has these `make` targets: `help`, `run`, `test`, `lint`, `install`, `uninstall`, `package`, `clean`. `uninstall` removes the launcher, the desktop entry and the icons, and leaves config, state and data.
- `make install` installs `scripts/<name>-live` as the command. It runs the checkout. A Rust app runs the last release build and rebuilds in the background for the next launch; a failed build never replaces a working binary, and its output goes to `$XDG_STATE_HOME/<name>-live.log`. A Python app runs the tree on the system Python (with dependencies, in a uv venv made with `--system-site-packages`), because `python-gobject`, GTK and libadwaita come from the distribution; `uv tool install` cannot see them.
- `<NAME>_SRC` points the launcher at another tree. `<NAME>_NO_REBUILD=1` skips the rebuild, for scripts that call the command often. `scripts/test-<name>-live` pins the launcher's behavior.

## Development and tests

- Nothing in a test or a dev run reaches the user's desktop: not their notifications, real data or real display. Run anything that might notify with `DBUS_SESSION_BUS_ADDRESS` pointed at a dead path (steno's `tests/__init__.py`), and stub `notify-send` in a test that checks a failure is announced (`scripts/test-reel-live`). Something that needs a bus gets one whose config names only its own service directory (`dbus-run-session --config-file`, as asst's `scripts/dev` does). A plain `dbus-run-session` still starts what `/usr/share/dbus-1/services` and `~/.local/share/dbus-1/services` hold, the installed asstd and the notification daemon among them, whatever `XDG_DATA_DIRS` says. This holds for a command run by hand to try something too: an app started from a shell with a scratch HOME will still tell the real desktop it cannot start. A GUI app has a dev entry point that runs it with isolated XDG folders, a private session bus that cannot start the installed daemon, and its window off the real display (asst's `scripts/dev`, steno's `start_broadway` in its tests).
- The window can be driven and captured through app actions, so a test or an agent can check it without a pointer (asst's `drive`, `snapshot` and `dump` in `devel.rs`).
- A test that writes or deletes refuses to run against real data (wallhelper's `make test`).
- To have the user test a change to an app, merge it into the main checkout without waiting to be asked, build it (a Rust app: `make build`, so the next launch does not stop to compile), restart their running copy (if they are actively focused on it or something is running, wait and say so). Do not open a window if it will appear on the user's display or steal their focus. Never give the user a launch command or a `<NAME>_SRC` to set. For apps, this replaces waiting for a yes before merging; revert a change they reject. Build after any other commit to the main checkout too.
