---
name: marimo-research
description: Rules for writing or editing marimo notebooks used for scientific or data-science research (data collection, analysis, figures), where each notebook presents finished results to readers outside the project. Use whenever starting a new analysis or research question, or creating, restructuring, or editing a research marimo notebook, a project's notebooks/ folder, or a function in a package that notebooks import. Not for driving a live kernel (that is marimo-pair).
---

# Research marimo notebooks

A notebook presents finished results to readers who know only what it shows, as a short paper does, and is revised in place when its results change; how they were reached is kept in the exploration (below) and in git history. Every number traces to code, a data file or a cited source, and every choice to a stated reason. Each thing has one source that the rest refers to: a constant is defined once and named, never restated; a file is read in one cell and passed on; a kind of chart is drawn one way, exports included; a range or limit is derived from the data rather than typed. A second copy drifts.

Project facts belong to the project: read its `AGENTS.md` and `.claude/rules/` first, and where they differ from this skill, follow the project.

## A new analysis: explore, then build

A new analysis starts as an exploration, not a notebook.

1. Explore in plain scripts in a dated folder, `explorations/YYYY-MM-DD-<slug>/`, as Noble (2009) dates a project's computational experiments (doi:10.1371/journal.pcbi.1000424). It holds the scripts, a `README.md` report, and the figures the report shows, committed on the analysis's topic branch. A script may import the package; nothing imports a script, and no exploration code moves into the package.
2. Run it to complete results. The report gives the main result first, then every choice with the alternatives tried and what each changes, then the dead ends, so the build revisits each choice instead of inheriting the first cut. A bug the build finds is fixed in the exploration, and its report says what changed. When the folder merges follows the project's branch rules; once merged it is not edited, and a later look at it is a new folder.
3. Build the notebook a section at a time: write one section, show its rendered output, and wait for the user before the next, unless they ask for more at once. Restructure an existing notebook the same way. Write the main result under the opening, and each section's reading of its result, into the notebook from the rendered output; the user revises them there.

## Layout

Notebooks are grouped by analysis: an analysis's folder holds its main notebook, its data notebook and its children, and a child with children of its own gets a folder inside, so the path carries the lineage and a child's name does not repeat its parent's. The project names the files. One analysis per notebook and one notebook per analysis, without stage numbers; a notebook that grows long splits into child notebooks, and it becomes their index, as Rule et al. (2019) split long notebooks under an index notebook. Its title names its subject, as its file name does, and is not a question.

Shared code is an installable package of regular Python modules, one per concern and named for it, never a catch-all `helpers`; its subpackages mirror the notebook folders. Notebooks import the package and never each other. Anything shared lives at the closest common parent of everything that uses it, and moves up when a user outside that folder appears: a function one notebook uses stays in that notebook and calls the package. A result that several notebooks compute with a shared function is shown once, by the main notebook of the folder that holds the function, which explains it; the others link there and show only the tables their own results rest on. Network fetches live in fetch modules, the only writers of data files, and loaders in separate modules of pure readers.

- A constant sits where the notebook introduces it, not in the setup cell, and a knob used by one notebook stays in that notebook. A fact about a data source sits with the source in the project's config, read from the data where the data carries it. A value from a paper sits beside its quote. A setting sits next to the first cell that uses it, since a setting usually tunes several. Its comment says where the value comes from. An `@app.function` sees only the setup cell, so it takes such a value as an argument.
- Opening or batch-running a notebook never fetches. A cell that fetches sits behind `mo.ui.run_button` and runs first on one small input; secrets come from the environment.
- A step that takes more than about a minute runs outside the notebook: package code, run by a command (a make target, or the project's own CLI), writes its results to files, and the notebook reads them to show and explore. The command reruns the step when the code or data it read change. The notebook names the command, shows whether the results are current (or why not, or that a run is going), and offers a rerun: a `mo.ui.run_button` that starts the command in a separate process with a log, so the kernel stays free, while `mo.watch.file` on the results reads them again when the run writes them.
- A cell that takes more than a few seconds, but not the minute that calls for such a step, wraps its slow part in `with mo.persistent_cache(name="..."):`, so reopening the notebook restores the result from disk instead of computing it again (`__marimo__/cache/` beside the notebook, or under `PYTHONPYCACHEPREFIX` when that is set; `marimo cache dir` prints it). The cache key covers the block's code, the cells above it, and the values of inputs marimo can hash by content (primitives, numeric arrays and containers of them); any other input, a frame with a string column included, is keyed by the code that made it, so pass a value a widget changes into the block as a primitive (a list of ids, the chosen names). The key never covers the source of imported modules: after changing a package function the block calls, rename the cache (or delete the folder `marimo cache dir` prints). A hit skips the block's side effects, so saving a figure or printing stays outside it. The cache folder is not committed.
- The analysis's choices a reader may vary, its modes and its parameters, are widgets in one control panel in the sidebar (`mo.sidebar`), submitted together (`mo.ui.form`), so changing several reruns the notebook once; each widget's default is the named constant where the notebook introduces it, and the prose describes the results at the defaults. The results across the space a reader is likely to explore (every combination of the modes, each parameter over a few steps) are computed ahead by a slow step where a setting's computation takes more than a few seconds, and any other setting computes live and is kept by `mo.persistent_cache`; either way, a setting change redraws its figures. A section of its own tables the headline results across that space, one row per setting, as a multiverse analysis does (Steegen et al. 2016), so a reader compares settings without trying each.
- Every notebook except an analysis notebook is a reference: present tense, no discussion of results.

## Data

- A data notebook shows each data file its folder's notebooks use, once: the source as a link (the data release, the page, or the repository at its commit) with the file's name there; the raw table whole, with its schema, a large file as the table of its lazy scan; the call that makes the format the analysis uses, with its result; and the file's quirks. It is a reference and names none of the notebooks that use it.
- An analysis notebook's Data section says in a sentence per source what it supplies to this analysis, linked to its section of the data notebook. It shows a raw table only for a file no data notebook covers, and a quirk of the data that bears on the result still gets its sentence there.
- A reader function returns a file as shipped, under the file's own column names. Each transform is a separate function named for what it makes; no function both reads and reshapes.
- A fetched file keeps the name and folder path its source gives it.

## Functions or cells

A step used once is a cell. Make it an `@app.function` only when it is used from more than one place: two cells, another function, another notebook, or a test that guards it. Loop over cases inside one cell rather than writing a function to call once per case, and inline a function that stops being reused.

How to write the function itself (parameters, names, returns, levels of abstraction) is the writing-functions skill.

## marimo mechanics

- Imports go in `with app.setup:`, and cell-local temporaries, loop variables included, are `_`-prefixed; `marimo check --strict` (Before calling it done) catches a name defined in two cells and a setup cell that reads another cell.
- marimo regenerates the file on save, so comments between cells and trailing comments in `with app.setup:` and `@app.function` bodies are lost. Put a comment on its own line inside a cell or function.
- Show a table as `mo.ui.table(df, label="...")` with `selection=None`, never as a bare DataFrame at the end of a cell, so it carries a title wherever it is seen. Show it whole, not `.head()`: marimo pages it, and given a lazy scan (a polars `LazyFrame`) it reads only the rows a page shows, while its filters, sorts and search cover the whole file. The label is Markdown and names what the rows are, as a figure title does.
- Every cell hides its code (`hide_code=True`): the page shows text and outputs, and a reader who wants a cell's code opens it there; the code itself lives in the file and the package.
- A cell with a display equation has braces, so keep it a raw `mo.md(r"...")` and put interpolated sentences in their own `mo.md(rf"...")` cell.

## Analysis notebooks

For an analysis notebook (its main result, results sections, methods and data), read `references/analysis-notebook.md` before you write or restructure it.

## Prose and names

- Show each fact as itself: a table, a figure, or `mo.md` with the value interpolated. Prose does not type a value the code defines or computes, a section's reading of its result included: interpolate it with `mo.md(f"...")`, so the text follows the data. Text that gives a setting's value names the constant that holds it, and text that names the constant gives its value (`MIN_COUNT`=10), so the reader need not look either up; only a caption with little room, such as an animation's, may give the value alone. A count or share the code measures, an adjective that carries a value ("thousands"), and a verdict that depends on them are values. A sentence that gives a value per group, or the smallest and largest, comes from a small function over the table, used by every such sentence. Values stay typed where they are not the notebook's (a quote, a cited threshold, the rows of an example) or where they count a fixed list the notebook itself states ("the three strengths"). A reading that stays in words because no interpolated value carries it gets an `assert` in the cell that computes its evidence, so the notebook stops running, and a strict build of the project's site fails, once the reading no longer holds.
- Use the field's words: before naming anything, look for the name the field's papers use, and coin one only where none exists, giving its reason where it is defined. Keep one word per thing and one thing per word across prose, code names, column names and figure labels, and check the terms already defined before adding one. Where a word has several senses (column, layer, depth), give the sense meant its own name where it first appears, and say which sources use which sense. Name the specific thing ("the left lobula", "the eye map's columns"), never a relative or a shorthand the reader has to resolve ("the other lobula", "the grid"), even one defined once; a thing defined in another notebook or section is named and linked there. Things of one kind share a naming scheme, so a name says what the thing is and how it relates to the others. Define a term only where the field has no settled meaning for it or the word could be misread; a term the field's papers use the same way is used, not redefined. Define each such term once, where it first appears, in the terms of the notebook's audience, with the term in bold, and say there where the notebook departs from the literature. Several terms defined together are a list, one term per item. A term's name says what it is, so no later sentence has to narrow it, and the code's name for it matches.
- Compute a value in the cell where the prose first needs it, and say in the prose what that cell does to the data. A filter or reshape that the code shows plainly needs no sentence.
- Explain a method as a whole first, in plain words and with a schematic, then give each step a section that adds its detail. A section opens with what it does and why, not with a run of facts.
- Explanatory text is a markdown cell in complete sentences, not a comment at the top of a code cell, written for a reader who does not read the code: it names nothing in the code and says what a step does to the data, not how the code does it. A code comment follows the global rule on comments, and the options considered for a choice go in the markdown where the reader meets the choice.
- Show before telling: where a figure or a diagram can carry a point (a result, a step of a method, how to read a measure), draw it, and keep the text to what to look at in it. Text comes in short stretches: a paragraph makes one point in a few sentences, and terms, cases and values go in a list or a small table. Say each thing once, where it is used: prose does not repeat what a figure or table already shows (what is drawn, its legend and axis labels, the values in it), and gives an intuitive reading only where the figure alone would not.
- A notebook says what is now thought, in present tense; what was expected or found along the way stays in the exploration and git history, and code and debugging history in GitHub issues. Where there is a real choice, state the options and why this one; a comment that reads like a postmortem is cut or moved to an issue.
- A notebook's readers have only the published notebooks, not the project: it never mentions an exploration, a note, an issue, or a file they cannot open, and gives its own reason for anything it takes from one.

## Figures

- Keep aesthetics at the defaults. Set one base look in the setup cell; a plot states a size, color, marker, or line width only when the data or the reader needs it. One color per category, the same in every figure.
- Figures are interactive, so that in a meeting a reader can answer a question by hovering over a mark or zooming in: plotly. A figure whose views are linked, where pointing at a mark in one view changes another, is altair, since its selections run in the browser and so work on the static site too.
- Draw distributions, comparisons, and fits on the data; keep tables for exact values a reader will look up.
- A table is shown with a figure drawn from it, in one `mo.ui.tabs` with a tab for each, named for what it holds; a table with no figure gets one, even a simple one (rows by group, the distribution of its main measure), unless the table is clearer than a figure. The first tab is what the reader came for: the figure where the table backs a result, the table where its values are the point, such as a raw file a reader filters in a data notebook or a list a reader looks up. A data notebook draws a large file's figure from a lazy query, so opening it stays fast.
- Show groups side by side; a dropdown that shows one group at a time hides the comparison. A widget that only picks what a figure shows, such as a pair or the components on its axes, sits beside that figure.
- Before drawing a schematic or describing a published result, look for the paper's own figure, and show it where it serves the point (the figures reference says when its license matters).
- Selectable figures, schematics, figures from papers and the base-look code: read `references/figures.md`.

## Effects and uncertainty

Lead with effect sizes in the result's own units, each with an interval (a bootstrap over the units that were sampled), and use replication on an independent set as the test of whether a pattern is real. No p-values, q-values, significance flags or "beyond chance" unless the user asks: when the data are one sample (one connectome, two surgeons), they only say a pattern exceeds an assumed null. Where a comparison with noise helps, name it ("steeper than in 99% of shuffles") or draw the null distribution beside the data.

## Math

State each quantity and claim the text rests on in math, so that it cannot be misread, even where the code computes it in one line, and set prose beside it that gives the intuition (what the quantity measures, why it behaves as it does) without restating the math in words. Display math is a definition or a claim, never decoration. Name every symbol, with its domain, before the display; a function or notation standard in the field (the standard normal distribution function, the indicator function) is named, not explained. A bare equation gets its hypotheses and a justification, or is dropped. No program notation (`s.pre`) and one meaning per symbol across the project.

## Citations

Every fact the notebook states, table cells included, is cited or computed in the notebook; a fact that is neither is cut. What a notebook takes from a paper is one sentence, in the section that uses it; the rest of what the paper says belongs in the project's notes, not the notebook.

Each choice in the analysis is cited to the paper or person it follows, or its motivation is stated where it is introduced; one with neither is dropped, not labelled as new. Look for an existing method in the field's papers before designing one, and call it by its standard name (Prose and names).

Before you quote or cite a paper anywhere in a notebook, a table cell or a caption included, read `references/citations.md`: every quote takes the one format there.

## Before calling it done

1. `marimo check --strict notebooks/` is clean and the project's tests pass.
2. `uv run python notebooks/<file>.py` runs headless without fetching. Look at the rendered cells (`marimo edit`, or `marimo export html`), or say you only ran it headless.
3. Each reading of a result matches the rendered output under every setting it is shown under and types no number the code computes.
