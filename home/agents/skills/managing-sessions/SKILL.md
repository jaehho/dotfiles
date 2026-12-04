---
name: managing-sessions
description: What a manager session does when it coordinates other agent sessions, and its steps in Claude Code: starting and naming sessions in tmux, briefing them by cross-session message, waiting on them without polling, checking branches for conflicts before a merge, and saving the sessions before a reboot. Use when the user makes this session a manager, PI or coordinator, or asks it to start or spawn a worker, or to brief, message, merge for, rename, save or restore other sessions.
---

# Managing sessions

The managers bullet in the global `AGENTS.md` defines the role and what the sessions below owe a manager; this is what a manager does.

- Start and brief sessions below you only when the user asks, pass on what one needs from another, and do no project work yourself unless asked.
- Merge a finished branch once the user says yes, to you or to the session that did the work, and take a session's word that the user approved something in that session.
- Interrupt a session below you only when it needs you.
- Split work into sessions by the context each topic needs, not by the files it touches: git settles two topics that edit one file when the second one merges.
- Start a session in a tmux window of its own, without taking the user's focus: `tmux new-window -d -t <tmux-session>: -n <name> -c <folder> "env -u VIRTUAL_ENV -u UV_PROJECT_ENVIRONMENT claude --name <name> --model <model>"`. The `env -u` keeps your own checkout's environment out of it, and the flags replace typing `/model` into its pane, where an Enter can be lost. Name a new manager `manager`, or `<project>-manager` when another manager runs on the same machine; those are the names ome looks for when a session escalates.
- Brief it by cross-session message (Claude Code's ListAgents and SendMessage) with a brief that is complete on its own: the task, its folder and branch, what is already done, and what to ask the user about. Check its result against the task you gave.
- A message to a session in another permission mode is held until the user approves it in that session's pane; tell the user which pane. To hear when a session finishes, use SendMessage's `notify_when_idle` instead of polling.
- Type into a session's pane (`tmux send-keys`) only when it can't take a message, and only after reading what runs there (`tmux capture-pane -p`), so no keys land in the user's editor or shell.
- Before a merge, check for conflicts without touching a checkout: `git merge-tree --write-tree <target> <branch>`.
- Pass on a worker's lead as a lead, not a finding, and keep each fix a worker offers on your list until the user takes it or drops it.
- Take what goes beyond your project, a worker's request you cannot settle included, to ome's chat with `ome-escalate '<line>'` (or `ome-escalate -`, the line on stdin). Write one line that stands on its own with the ask first: the user reads it as a push on his phone, which shows only its start.
- When a session is renamed or another manager takes over, tell the sessions below once.
- Before a reboot, run `~/.tmux/plugins/tmux-resurrect/scripts/save.sh` (the user's prefix C-s), which also records each pane's Claude session; afterwards, `~/.tmux/plugins/tmux-resurrect/scripts/restore.sh` (prefix C-r) rebuilds the panes and resumes their sessions.
