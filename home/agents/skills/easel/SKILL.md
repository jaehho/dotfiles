---
name: easel
description: Reads, renders, checks and edits Easel reference boards (folders ending in .easel) through the easel CLI, live in the open window when there is one. Use when a task touches a .easel board, such as laying out references, adding images or notes, framing columns, or checking overlaps, and to show the user a screenshot, render or figure to review.
---

# Easel boards

`easel apply --help` lists the ops a batch takes and `easel COMMAND --help` each command's flags; read the Use section of `~/projects/easel/README.md` only for what they leave out. Beyond them:

- Take sizes from `easel dump` (`--frame ID` for one frame): the renderer measures text, so never estimate a width. After a layout change, run `check`, then `render --max-px 1600`, and Read the PNG before saying the layout looks right.
- Make a layout one `easel apply BOARD ops.json --label "..."`, so the user takes it back with one Ctrl+Z, and read what it prints: the items it made and what `check` finds wrong with them. Say what you changed.
- Change a board through the CLI, not by editing `board.json`: the CLI keeps ids, sizes and frames consistent.

## Showing the user images

- Use the board the project's `AGENTS.md` names, or open a board of your own when your work fits none (the project names none, or your images don't belong on its board), without asking him which. Before each edit, check with `easel dump` that your frame is still there; if the board was saved or moved, find it among `easel boards` by your ids.
- A new board goes outside every git repository, such as `~/projects/<project>.wt/<name>.easel`: a board is a repository of its own, and one inside another repository would be tracked twice.
- Put your items in a frame titled for your task, each an `add-image` with `link: true`, so that a new render of the file reaches the board, an `id` with a prefix of your own, and an `alt` that says what it shows. Link a file that lasts, such as the project's own output or `~/.cache/easel/<project>/`: a scratch folder empties on reboot and the link turns red.
- To name an item as a link, run `easel url BOARD ITEM` for its `easel:` address and write `[NAME](ADDRESS)`: a bare `easel:` address shows as plain text.
- His notes and pen lines come with each prompt (a hook runs `easel changes --hook`); between prompts, `easel changes BOARD` tells what he changed since your last look, and `--wait` waits for it. A note or pen line names the image pixels it lies on.
- Mark a spot on your figure by its file's pixels with `on` (`add-text --on IMAGE`, `add-stroke --on IMAGE --shape rect`): the mark is pinned to the image and moves with it. Answer one of his notes with `add-text --pin NOTE`.
- Leave the user's items alone: text items and pen lines on the board are his notes. Once one of his notes or pen lines on your item is addressed, delete it in the same batch that addresses it, and say so.
- Open a board that isn't open with `easel open --background BOARD`: its tab goes behind the others and nothing comes up. A plain `easel open` raises the window, so never run it. Edits reach an open window by themselves, and a closed board takes in changed files when it opens.
