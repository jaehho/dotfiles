# Writing agent files, rules, skills, hooks, and READMEs

Claude Code checked 2026-10-09, its `AGENTS.md` support 2026-11-28; Codex and Antigravity checked 2026-11-28 (their docs, and Codex's source on main; installed Codex is 0.172.0). Codex and Antigravity were removed from this machine and these dotfiles on 2026-12-03; what is said about them below is kept as reference. These tools change, so recheck the sources at the end before you rely on a number here.

Terms: a harness is the program that runs the model: Claude Code, Codex, or Antigravity (`agy`, which reads `~/.gemini/config/`). An agent file is the instructions a harness loads as context: `AGENTS.md`, with a `CLAUDE.md` link beside it for Claude Code. The frontmatter is the block at the top of a SKILL.md file, between `---` lines. Compaction is a harness's summary of a long session, which frees context.

## Principles

These are working rules we derived from the sources below.

- Prefer a few fundamental rules to many specific ones, so each file reads plainly to a person. When an agent errs, find the general rule the mistake breaks and state or sharpen that one instead of adding a rule for the case, and do not add rules that guess at what might go wrong or be needed. The same holds for skills. Steps for one kind of task go in a skill.
- A complaint about one case is not a ban: write the rule as what to do, not as "never" plus the thing complained about, and leave out an option the user does not want used, since naming it in a rule draws agents toward it.
- Give a rule an example only where its terms are unclear without one, and pick one every reader shares. A list of cases narrows a rule: agents read it as the rule's whole scope and miss the cases it leaves out.
- One owner per rule. State it in one file. Other files point to it.
- A test, linter or hook owns any rule it can check. Prose states only what no check can see. Hooks run only in Claude Code here, so a guard a hook backs (on uncommitted work, on the user's focus) keeps its line in an `AGENTS.md` for the other harnesses; a hook that only reminds, such as outside-edits' `@claude` handling, reaches Claude Code alone.
- Put a rule where it loads at the right time:
  - The global `AGENTS.md` (`home/agents/.agents/AGENTS.md`, which each harness reads through a link in its own folder): every session of every harness.
  - A project's `AGENTS.md`: every session started in that project or a folder inside it, in every harness. A session started above it loads it only in Claude Code, once Claude reads, writes or edits a file there (a single-file `cat` counts). Codex and Antigravity never read past the repo root, so a session started in a nested repo misses its parent's file; Claude Code reads every `CLAUDE.md` above the folder it started in. A session started elsewhere (`~/dotfiles`, a sibling worktree) never loads it.
  - `.claude/rules/*.md` with `paths:`: Claude Code only, when Claude opens a matching file. The other harnesses never read them, so the project's `AGENTS.md` points to each one, as dotfiles' does.
  - A skill: in every harness, when the agent judges that a task matches the skill's description.
  - A test or linter: each time it runs. A hook: each time Claude Code fires it.
- Keep a rule at its scope. Preferences for every project go in the global file. Facts about one project go in that project. A method that applies to several projects is a skill.
- A rule earns a place only if a transcript shows an agent needed it or it guards against something irreversible. Keep facts an agent cannot infer and the user's stated environment and decisions. Do not add taste or format preferences framed as improvements, restatements of default behavior, or rules another file owns. Before adding a rule, name the session where an agent needed it (or the irreversible step it guards), and look for one to merge it into or remove.
- A commit that adds or changes a rule says why in its body: the project, date and mistake that prompted it, and the user's words that asked for it, quoted. One rule per commit, so each carries its own evidence.

## Agent files (`AGENTS.md`)

- Every harness loads it as context at the start of a session (the Principles say which files load when). It is not enforced configuration. Concrete, concise instructions (a command, a path, a name) are followed more consistently than vague ones (Claude Code docs); that is a reason to word a rule precisely, not to add rules for cases.
- Claude Code (2.1.277 or later) reads `AGENTS.md` itself only when no project `CLAUDE.md` is in the working folder or above it. Here each `CLAUDE.md` is a link to the `AGENTS.md` beside it, so Claude Code reads the same file even where that support is off (before 2.1.277, the built-in plugin disabled, or the first session after an upgrade from 2.1.276 or earlier). Codex reads `AGENTS.md`, and `CLAUDE.md` only where `project_doc_fallback_filenames` names it. Antigravity reads `AGENTS.md` or `GEMINI.md`.
- No length target: the first Principle decides what stays. Limits to know: Claude Code's docs suggest under 200 lines; Codex stops adding project files once they reach 32 KiB together (`project_doc_max_bytes`); Antigravity truncates a rule file over 24,000 bytes, and its global and always-on rules share 20,000 tokens. Point to another file with a plain path and say when to read it: a Claude Code `@path` import loads at launch, so it saves no context, and other harnesses may not expand it.
- Drop file-by-file descriptions, anything an agent can read in the code, long procedures (move those to a skill), and facts that change often.
- Cut test (Claude Code docs): "Would removing this cause Claude to make mistakes? If not, cut it."
- If an agent skips one rule, emphasize that line alone. Emphasis on many lines leaves none of them standing out.
- Run `/doctor prompt-audit` in a Claude Code session (version 2.1.283 or later). It reports stale references and conflicting files, and it changes nothing until you approve.

## Path-scoped rules (`.claude/rules/`, Claude Code only)

- Each file covers one topic.
- A file without `paths:` loads at launch, like `CLAUDE.md`.
- A file with `paths:` (a list of globs) loads when Claude opens a matching file:

  ```
  ---
  paths:
    - "src/**"
  ---
  ```

## Skills

- Skills load from their description, since the user rarely names one. Make a skill manual-only only when he asks, in the skill's own folder: `disable-model-invocation: true` in the frontmatter for Claude Code, and `policy: allow_implicit_invocation: false` in `agents/openai.yaml` for Codex.
- The frontmatter has `name` and `description`. In every harness the agent starts with each skill's name and description and uses the description to decide when to load the body. Say what the skill does and when to use it, in the third person, with key terms first. The API caps the description at 1,024 characters. Claude Code cuts the description plus `when_to_use` at 1,536 characters in the skill listing. Codex fits the whole list into 2% of the context window (8,000 characters when it doesn't know the window) and shortens descriptions first when it overflows.
- Claude Code's docs say Claude consults a skill only for tasks it cannot easily do alone, so a short, one-step request may not trigger a skill that matches it.
- Each skill's description sits in context every session, in every harness. The body loads when the skill is invoked and stays in context. In Claude Code, compaction keeps the first 5,000 tokens of each invoked skill.
- Keep in SKILL.md what most uses of the skill need, and move detail into files it links, one level deep: no reference file should link to another. Start a reference file longer than 100 lines with a table of contents. Anthropic's authoring guide gives 500 lines as an upper bound (its skill-creator says 300); Codex's skill-creator says a large upper bound is not a target.
- Give each link a line that says what the file holds and when to read it.
- Keep the body concise. State what to do. Add a short reason where a rule could be applied wrongly. The Claude Code docs say to state what to do rather than narrate why; the skill-creator guide says to explain why. This line is our reconciliation of the two, not a quote.
- Match the detail to the risk. Give exact commands for fragile steps. Give a direction where judgment is needed.
- Test with the models you use. A skill written for one model may need more detail for another. Before and after each change, run three realistic requests and check the results against the skill's checklist.

## Hooks

- Hooks (Claude Code's, in `home/claude/.claude/hooks/`, wired by `settings.json`) inform and never block or hold up a turn, except a guard for something the global `AGENTS.md` says never to do, as `playwright-guard.py` keeps a browser from taking the user's focus.
- A hook answers fast and reports only what is new, naming the right author. One that waits on a hung program holds up every turn, and standing findings repeated after every edit, or a change blamed on the user that a subagent or a stow link made, teach agents to ignore it.

## READMEs

- GitHub's guidance: a README "should only contain information necessary for developers to get started using and contributing to your project." Longer documentation goes to a wiki.
- standard-readme is a community spec written for libraries. Its required sections are Title, Short Description, Install, Usage, Contributing, and License. Sections must appear in the spec's order. Keep a Long Description to a few paragraphs and move the rest to Background. A Table of Contents is required only in READMEs of 100 lines or more.
- Give a contact line and a license if other people will use the repository.
- Test the README commands that a test can run, such as an import and a call to an entry point, so they do not drift.

## Sources

- Claude Code, memory (CLAUDE.md, rules, imports): https://code.claude.com/docs/en/memory
- Claude Code, AGENTS.md support: https://code.claude.com/docs/en/memory#agents-md
- Claude Code, best practices: https://code.claude.com/docs/en/best-practices
- Claude Code, skills: https://code.claude.com/docs/en/skills
- Claude Code, hooks: https://code.claude.com/docs/en/hooks
- Agent skills, authoring best practices: https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices
- skill-creator guide (Anthropic plugin; local copy at `~/.claude/plugins/marketplaces/claude-plugins-official/plugins/skill-creator/skills/skill-creator/SKILL.md`)
- Codex, AGENTS.md: https://learn.chatgpt.com/docs/agent-configuration/agents-md (developers.openai.com/codex/guides/agents-md redirects there)
- Codex, AGENTS.md discovery and trust in the source: https://github.com/openai/codex/blob/main/codex-rs/core/src/agents_md.rs
- Codex, skills: https://learn.chatgpt.com/docs/build-skills
- Codex skill-creator guide: https://github.com/openai/codex/blob/main/codex-rs/skills/src/assets/samples/skill-creator/SKILL.md
- Antigravity, rules: https://antigravity.google/docs/rules
- Antigravity, skills: https://antigravity.google/docs/skills
- GitHub, About READMEs: https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-readmes
- standard-readme spec: https://github.com/RichardLitt/standard-readme/blob/main/spec.md
- IFScale, "How Many Instructions Can LLMs Follow at Once?": https://arxiv.org/abs/2507.11538. The abstract reports that even the best frontier models reach 68% accuracy at 500 keyword-inclusion instructions in a business report task. It gives no values below 500. Read it as support for fewer rules per file, not as a threshold.

## Not verified

- Whether a path-scoped rule loads when Claude creates a new file. The docs say the rule loads when a matching file is opened.
- Whether a shorter skill helps a smaller model. Test it with the model you use.
- Whether Codex loads a project's `AGENTS.md` where `config.toml` does not mark the project trusted: `agents_md.rs` skips untrusted projects, and `config.toml` marks only dotfiles and wombat trusted.
- Whether Codex expands `@path` imports inside `AGENTS.md`; its docs don't say.
- Whether Antigravity follows a linked skill folder or a linked `SKILL.md`; its docs don't say, and the 2026-11-25 migration could not run Antigravity to check.
- Whether Antigravity can keep a skill manual-only: its skills docs (2026-11-28) list only `name` and `description` and no such setting, so tutor, linked into `~/.gemini/config/skills/`, may load there on its own.
