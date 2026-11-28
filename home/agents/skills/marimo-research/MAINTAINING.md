# Maintaining the marimo-research skill

The agent does not load this file: SKILL.md does not link it.

The general rules for writing skills are in the dotfiles guide that the global `AGENTS.md` points to; this file holds only what is particular to this skill.

A rule earns a place in this skill only if a research notebook on any topic, in any field, is better for it, not merely different. A one-off preference, a data-specific fix, a palette or a tool chosen for one project's data, and a shape (a heading, a file name, a size) stay in the notebook or the project's `AGENTS.md`, and examples use generic data.

- When the user suggests a change to one notebook, make it, then decide
  whether it passes the test above.
  If it does, end the reply by offering the skill change as exact text,
  naming the section.
  Do not edit the skill until the user agrees, unless they asked for the
  skill change directly.
- Edit the stow target `~/dotfiles/home/agents/skills/marimo-research/`
  (not the `~/.claude` symlink) and commit in `~/dotfiles` with only the
  skill's files staged.
