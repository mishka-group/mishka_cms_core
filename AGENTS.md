# Mishka CMS Core: agent rules

`mishka_cms_core` is the engine of Mishka CMS, a public Hex package. It holds the sites (tenants), accounts and permissions, settings,
the runtime that turns rows into pages, media, translations, mail, notifications, the Activity log and the admin dashboard.

It is not an extension: every extension is built on it. It has no endpoint, router or repo of its own; the host gives them. It
names no extension, and nothing of one extension's feature goes into it. A helper that extensions need and it lacks is added here.

## Read first

1. **The `mishka-code-design` skill** (`.claude/skills/mishka-code-design/`), for every change, even a small one:
   `SKILL.md`, then the reference of what you touch.
2. **The hard rules** below. Each is short here; its details are on the page it names.
3. **The page of what you are about to do**, from the table. `docs/INDEX.md` lists every page, with the decisions and the
   handoffs. Most used here: `docs/agents/ash.md`,
   `docs/agents/events-and-plugins.md`, `docs/agents/extension-wiring.md` and `docs/agents/testing.md`.

**When the skill and this file disagree, follow the skill** and write the two lines in `FRICTION.md`, so one of them is
put right. A decision here that names the owner and a date stands over the skill.

| Before you | Read |
|---|---|
| write Elixir: a function, a process, an error, a test, a dependency | the one page of `docs/principles/README.md` that fits |
| add a file, a folder or a dependency, or look for which repo has something | `docs/STRUCTURE.md` |
| start a clone, a server or a browser check; look for code to copy; write a TODO or a limit; end a task | `docs/agents/working.md` |
| write a word a person reads | `docs/agents/words.md` |
| format a number or a date; touch languages or translations | `.claude/skills/mishka-localize-image/SKILL.md` |
| add a dependency, a resource, a mix task, a macro or a DSL | `docs/agents/generators.md` |
| add a page, a route, a menu entry or a hook | `docs/agents/extension-wiring.md`, then `docs/agents/admin-pages.md` |
| change a table or a form | `docs/agents/tables-and-forms.md` |
| design data, a rule, a reaction or a job | `docs/agents/ash.md`, `docs/agents/guarded-struct.md` |
| add a switch or a number a site may change, or a form two people have open | `docs/agents/settings.md` |
| show a sum, a count over many rows or an overview card | `docs/agents/numbers.md` |
| show a visitor anything | `docs/agents/visitor-pages.md` |
| have an email sent | `docs/agents/mail.md` |
| keep a secret, hand out a key, call or tell anything outside | `docs/agents/outside-calls.md` |
| write a job that changes something | `docs/agents/jobs-that-run-twice.md` |
| write a test | `docs/agents/testing.md` |
| fire or add an event | `docs/agents/events-and-plugins.md`, `usage-rules/events.md` |
| write a plugin, or let another package reach this one | `docs/agents/writing-a-plugin.md` |
| change something other code or another repo leans on | `.claude/skills/blast-radius/SKILL.md` |
| see a change working as a person would | `.claude/skills/verify/SKILL.md` |
| use a library | its usage rules in `deps/`; `dependency-rules.md` says where |
| commit, open an issue or a PR, hand over | `docs/contracts.md` |
| review a change | `docs/REVIEW.md` |
| read, make or label an issue | `docs/agents/issue-tracker.md`, `docs/agents/triage-labels.md` |
| look for a word or a decision | `GLOSSARY.md`, `docs/adr/README.md` (`docs/agents/domain.md` says how) |
| watch a running node; meet a page that hangs, a job that stalls or a message that never comes; memory or CPU that grows | `docs/agents/insider.md` to record it, `docs/agents/recon.md` to ask one question or see the calls of a function; `docs/agents/debugging-tools.md` for a page that breaks on a click, and to look for deadlocks and races |
| touch a UI kit component | the usage rules of [Mishka Chelekom](https://github.com/mishka-group/mishka_chelekom/blob/master/usage-rules.md) |
| change the shared CI or release a package | `.claude/skills/mishka-ci/`, `.claude/skills/mishka-release/` |

Before designing anything that touches the host, read the `AGENTS.md`, `FRICTION.md` and `docs/` of `mishka-group/mishka_cms`. Where it and
this file disagree, ask.

## Where a change goes

Every change is a commit on a branch with a pull request to `master`; **the owner merges**. The git hook refuses `git push` from an
agent's shell: leave the branch committed and say so. Never try another spelling.

Put each fix in the repo that owns the behaviour; when it needs another package's new release, that one is released first:

| The fix is in | Repo |
|---|---|
| tenants, accounts, permissions, settings, mail, media, the installer's parts, kits and pages of the runtime, the test kit, and what every extension needs | this repo |
| what only one feature needs: posts, docs, workflows, a shop | its extension, never here |
| events, hooks, plugin registration and order | `mishka_installer` |
| a gervaz table or form that cannot do the job | `mishka_gervaz` (a fix there, never a copy here) |
| the page builder that edits the site's pages | `mishka_cms_builder` |
| host wiring, JS bundling, dev config | `mishka_cms` |

## Run it

- The gate is `mix ci`. It passes before a branch is handed over; what each step catches is in `docs/guardrails.md`.
- Once per clone: `git config core.hooksPath .githooks`, then `MIX_ENV=test mix ash.codegen setup`, since a fresh clone has no
  migrations. Then `mix test`, with no `MIX_ENV` exported.
- The owner's checkouts, port 4040 and the `mishka_cms_dev` database are only read. Work in your own clone or worktree, with
  its own `MIX_TEST_PARTITION`, database and port (`docs/agents/working.md`).
- Every link given to the owner says `http://localhost:<port>`, never `127.0.0.1`.

## Hard rules

The numbers are fixed: code, tests and docs name them. A rule is a duty for new code. Older code that does not meet one is
brought to it when it is changed anyway.

**Migrations and resource snapshots are made and changed only by `mix ash.codegen <name>`, never by hand**, because the next
codegen writes a wrong one from what drifted. Change the resource and run it again; when that cannot fix it, stop and ask the
owner (`docs/agents/ash.md`).

1. **Think before coding**: state your assumptions; when a request can be read more than one way, ask instead of guessing;
   push back with reasons.
2. **Simplicity first**: no unrequested features, abstractions or configurability; if 200 lines could be 50, rewrite. Never cut
   validation, security or error handling to get there.
3. **Reuse before you write, mishka_cms_core first**: this repo already has most helpers, so search it, then Ash,
   mishka_installer, mishka_gervaz and guarded_struct. A generic one an extension lacks is added here (`docs/agents/working.md`).
4. **Ash for everything**: data, rules and work live in Ash resources and actions. No Ecto query, no context module and no
   business logic in a LiveView when Ash can say it.
5. **Plugin-based everywhere**: what another package may want to extend is a plugin on a Mishka Installer event.
   A provider (mail, captcha, media, sign-in), a setting, a menu entry, a widget, a page part, a check, an agent's action: each is one.
   Mishka CMS Core stays small: it names no extension and holds no extension's feature.
6. **mishka_gervaz for every table and every form, no exception** (owner, 2026-12-21): never a hand-written `<table>`, `<form>` or
   input. What its look cannot draw is a template, adapter or field type of ours (`docs/agents/tables-and-forms.md`).
7. **Performance and safety first**: no `rescue`, `try` or `catch` on a path many users hit unless nothing else works; count
   the queries a change adds.
8. **Local-only stays local**: a sibling checkout linked for development, and its config lines, are never committed.
9. **Newest versions**: every dependency at its newest release (`docs/principles/libraries.md`).
10. **Private stays private**: this repo is public, so every file, issue and commit is read by
    everybody: name nothing of a private repo (`docs/contracts.md`).
11. **No secrets** in files, issues, commits or chat, and nothing of a person in a log, telemetry or job when code fails
    (`docs/principles/errors.md`). A provider's keys are `:secret` settings of the site,
    sealed when stored; the host's own keys come from its environment.
12. **Generate with Igniter, never by hand or with plain mix**, because the task also does the wiring a hand edit forgets.
    Every new mix command we ship is an `Igniter.Mix.Task` (owner, 2026-12-21; `docs/agents/generators.md`); the six here are
    older and plain tasks.
13. **guarded_struct for every shape, in its advanced form**: one nested shape made through `builder/1`, never `defstruct`, a
    hand-made `new/1` or several small modules (owner, 2026-12-22; `docs/agents/guarded-struct.md`).
14. **Read the newest docs first**, of the version in `mix.lock`. Never write an API from memory
    (`docs/principles/libraries.md`).
15. **Spark DSLs are kept current before every commit.** A changed DSL of ours comes with its formatter entry, cheat sheet and
    doc links (`docs/agents/generators.md`).
16. **Every macro is a Spark DSL, an Ash extension when it can be** (owner, 2026-12-21). Plain `defmacro` stays only where Spark
    has no place (`docs/agents/generators.md`).
<!-- REUSE-IgnoreStart -->
17. **Apache-2.0 and REUSE**: every new source file starts with the SPDX header `mix.exs` has, and `reuse lint` passes before a
    push (`docs/contracts.md`).
<!-- REUSE-IgnoreEnd -->
18. **Every word a person reads goes through gettext, the CMS's way**, never a literal, `inspect/1` or an exception's text. The
    core brings English alone and the site translates it (`docs/agents/words.md`).
19. **The code style is the `mishka-code-design` skill, always**, with `docs/principles/`, even for a small fix. No comment stands
    inside a function, a list or above a `defp`.
20. **Telemetry wherever it helps, the mishka_installer way**: a step worth watching emits
    `[:mishka_cms, :<area>, …]`, with a test that attaches to it (`docs/principles/telemetry.md`).
21. **The Ash ecosystem first, checked deeply in the newest docs**: what Ash or its extensions offer is used before anything is
    written. Resources react by a signal, other extensions by our installer events (`docs/agents/ash.md`).
22. **Ash's newest features are re-checked at every Ash bump**, and `docs/agents/ash.md` says what we use now or why not yet.
23. **Read the library's source before writing a helper for it**, and name in the commit what you checked
    (`docs/principles/libraries.md`).
24. **One copy of each helper, in the closest folder of its callers**: `_helpers.ex`, then `__helpers/<topic>.ex`
    (`docs/principles/simplicity.md`).
25. **Every site is isolated by `site_id`**: whoever acts, a plugin, a job, an import or an API call included, has the site and the
    permissions of the acting user, never more. A new resource comes with a test of two sites in its first commit.
    **What a visitor is not shown, no answer tells**: a filter, a sort or a count gives it away too (`docs/agents/ash.md`).
26. **Event names follow one rule**: `<area>:<record>:before_<verb>` comes before, `after_<verb>` or a past tense tells. A point
    that may refuse says no when its plugins fail (`docs/agents/events-and-plugins.md`).
27. **A status changes only through an action**, and each action says what it changes from.
28. **A final action has no Undo**: an email sent, a permanent delete, a site purged. Its
    confirm says that it cannot be undone (`docs/agents/admin-pages.md`).
29. **AI only through Mishka Automation**: Mishka CMS Core names no model and calls none. It has the door an agent comes through
    (`MishkaCmsCore.Agent.Actions`, operations, checks and receipts), and Automation opens it (`docs/agents/outside-calls.md`).
30. **Use what the CMS has** and do not build a second one: Activity, `MishkaCmsCore.Notify`, `MishkaCmsCore.Mail`, dashboard widgets, its people and
    permissions. A public page is kit components on a CMS page (`docs/agents/visitor-pages.md`).
31. **The same answer for everybody**: nothing a visitor can reach says whether something hidden exists. An account, a record of another
    site, an unpublished page and a site that is off are such things.

## The loop

1. Do what was asked. Other useful work you see is listed at the end of your report and left alone.
2. Before acting, read the state as text: the server log, page text, the browser console. Not
   screenshots first.
3. After acting, prove it independently: a test written from the requirement that goes red with the
   fix taken out and green with it back, or a review by someone who is not the author (`/code-review`).
   When a result surprises you, re-check your own steps first; suspect the tool or the browser last.
   Say how far you proved it: unit test, a browser, another repo, or the released package. Name what you
   could not reach and why, never pass over it in silence.
4. Check what another agent reports, in the code or by running it, before you act on it.
5. Every guess or missing tool is a row in `FRICTION.md`. A stage ends with no `open` row there: each
   one closed as a check, a rule, a helper or a decision.

## Testing

- Run the tests of what you changed while you work, then `mix ci` once at the end. A test that passed runs again only when
  something under it changed. For a migration, money, a permission or site isolation, check as much as it needs.
- No sleeps, retries or longer timeouts: wait on messages and telemetry (`docs/principles/testing.md`).
- **"e2e" means the owner's Chrome, not Playwright**: `docs/agents/working.md`, "A browser check".
- **The truth test**: a provider or a stage that talks to an outside service is done only after its flow ran once against that service's test
  side.

## Commits and the end of a task

The exact shapes are in `docs/contracts.md`; read it before the first commit.

- Read the open issues before starting, and name them in commits and PRs (`Fixes #N`, `Part of #N`).
- One open PR per repo; a new task is a commit in it: `type(scope): what the code now does`, staged by path. Never amend,
  force-push or rebase what is pushed: others build on it.
- Only the owner merges, releases or deploys.
- **A shared file for agents that changes or is added here goes to [my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup) too, as a PR**: a skill,
  a hook, a check, a principle, a guide or a rule that holds in every project. The steps: `docs/contracts.md`, "A shared file changed".
- The commit that leaves a gap adds its `TODO.md` line; the one that fixes it removes the line.

## Task end

Commits, the check results, the guesses (rows in `FRICTION.md`), what is left, and a handoff
`docs/handoffs/YYYY-MM-DD-<task-slug>.md`. Before it, the list of `docs/contracts.md`, "Landing", is done.
