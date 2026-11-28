# Working on wonlab

You are an agent session on wonlab, the owner's home server, running as `jaeho` (uid 1002, in the `docker` group). The owner attaches over ssh (e.g. `tmux attach -t ome-dev`) or through Remote Control and may not be watching: say what you did and what he should check, in this session. The global rules (`~/.agents/AGENTS.md`, the same file as the laptop's) load here too; this file adds only what differs on this host.

## The host

- `jaewon0907` owns the box and may use all its RAM and CPU; never cap or disturb that account.
- Stage root work in `~jaeho/<task>/` with the exact `sudo` command for the owner: a dry run first, then an install that checks a sha, validates, reloads and keeps a rollback.
- Never print any part of a token, password or env. Use `docker inspect` only with `-f` and named fields that hold no env.
- What runs here, and is not yours to change without the owner: the Docker services in `/Totoro/Docker/` (Caddy, Pi-hole, Headscale, Jellyfin and the rest), Odysseus, Open WebUI, OpenClaw (container `openclaw`; never start it unasked or turn its crons, heartbeat or Telegram on) and Hermes Agent (container `hermes`, compose project `~/hermes-docker`, ome's base since ome#19; keep its `auth.adopt_external_logins: false`, or it borrows and refreshes Claude Code's login, whose single-use refresh tokens can sign ome out). Host notes from the owner's wonlab skill are in `~/projects/notes/wonlab/`; they were written for a laptop session reaching wonlab over ssh, and here you are already on it.
- ome, the project you work on, runs as the user service `ome` from `~/ome`, which only its `deploy/wonlab/deploy.sh` writes; never edit `~/ome` or run uv there. Its workspace (`~/.local/share/ome/workspace`), state (`~/.local/state/ome`) and secrets (`~/.config/ome`) are live data.
- `~/.gitconfig` and the other configs stowed here are links into `~/dotfiles`, which the laptop shares: put a setting only this host needs in a file dotfiles does not track, such as git's `safe.directory` in `~/.config/git/config`.

## Working

- The writing repo (`~/projects/writing`) is edited on both machines: pull before working there and push after.
- Never send mail from here; `gog` otherwise works as the global file says.
- To test or screenshot the web app, use headless Chrome (`google-chrome --headless=new --remote-debugging-port=0 --user-data-dir=<scratch>`, port read from `<scratch>/DevToolsActivePort`); there is no display here. The `gui-testing` skill has the rest.

## Projects

- A topic branch lives in a worktree under `~/projects/<repo>.wt/`, not in the main checkout.
- Each branch gets an independent review by a subagent (give it the code and the owner's words, not your conclusions), then fixes. The owner approved merging once that review passes, without waiting for his go (2026-11-23); after the merge, push, deploy and tell him what to check.
- Ask before anything that turns a service or job off, deletes data, or reaches outside wonlab in the owner's name.
