# Zotero plugins

Start agent sessions at **this directory** (`~/projects/zotero`) for all Zotero plugin work, so shared docs stay in one project and this file loads: Codex and Antigravity stop at a child repo's git root and would miss it. Each child is its own git repo (separate GitHub releases): `zotero-citegraph/` (citation graph), `zotero-tray/` (tray icon instead of quitting), `zotero-annotation-images/` (tagged image annotations as PNG files) and `zotero-vim/` (vim keys in the reader: a fork of Alex Fink's Vim Mode, merged from its `upstream` remote on Codeberg, so its own `AGENTS.md` sets the code conventions). All four are plain-JS bootstrap plugins with no TypeScript or scaffold, so the MCP's `zotero_scaffold_*` tools are unused. `make help` lists each repo's targets.

## Shared rules

- Before handoff/commit: run that repo's `make check` (or `make test` if it has no live suite). Unit tests alone are not enough for plugin UI/API work. The live suite is the gate; the zotero-dev MCP is a probe for interactive debugging and does not replace it.
- Live Zotero tests use an **isolated** profile+data (`~/.local/share/citegraph-test`, `-profile`/`-datadir`/`-no-remote`), with `extensions.zoteroOpenOfficeIntegration.skipInstallation` set in the profile's `user.js`, since Zotero's LibreOffice installer otherwise writes into the user's real `~/.config/libreoffice` (jaehho/zotero#21), and the test window is parked off the user's screen as the gui-testing skill says. Never overwrite the user's installed plugin or kill their running Zotero.
- Release: `make release` in the plugin repo (tag + GitHub XPI + updates.json). Zotero auto-updates from `releases/latest/download/updates.json`. Side-loading an XPI into `extensions/` is not a release.

## zotero-dev MCP

Project-scoped in `.mcp.json`; talks Firefox RDP to the **test instance only** (`ZOTERO_RDP_PORT=6100`).

- The bridge XPI (`mcp-rdp@zotero.org`, `tools/`) is installed into the test profile by `zotero-citegraph/scripts/test-zotero-setup.sh`. Never install it into the user's daily Zotero: it serves privileged JS eval.
- Start the test Zotero first (`make check`, or `zotero -profile … -datadir … -no-remote`); the MCP cannot start it.
- Debug the bridge via `<test profile>/mcp-rdp-events.log`.

## Gotchas

Shared Zotero traps (install, API, live tests) are `gotcha` issues in jaehho/zotero; a plugin's own are in its repo.
