# asst

Rust tasks app on Nextcloud CalDAV. Decisions and architecture: `DESIGN.md`.

- **Never rewrite a VTODO from scratch.** Patch the stored server copy so properties from iOS or other clients survive; `ical.rs` tests pin byte-for-byte round trips.
- **The daemon owns sync and reminders.** The GUI, CLI and quick add are D-Bus clients; none of them talk to Nextcloud.
- **Test against the real server only in a throwaway list.** `make nextcloud-test` creates and purges its own. The user's lists sync to their iPhone.
- **Key new state by a repo's GitHub id or a list's href,** never by `owner/repo`, a list's name or a checkout's folder name. Those are labels and change with a rename or a hand edit; the id and the href do not. A name is for looking something up (#22).
- **Try every change in `scripts/dev`, never on the session bus or the screen.** asst is installed and running, and a plain `dbus-run-session` can still start the installed asstd with the real config and cache; the script redirects the bus's service lookup and runs a dev asstd against a local Radicale. `scripts/dev window` opens the GUI in a headless sway of its own, so no popover or grab of it reaches Jaeho's seat; `drive`/`snap` click and capture through app actions (`devel.rs`), `keys` types into it and `shot` captures the sway's whole output.
