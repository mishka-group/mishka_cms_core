# Mishka CMS Core: handbook index

Short pages for people and agents. A page that is not reachable from here fails
`test/mishka_cms_core/agent_files_test.exs`.

## The rules

| Page | Holds |
|---|---|
| [../AGENTS.md](../AGENTS.md) | the agent rules |
| [the `mishka-code-design` skill](../.claude/skills/mishka-code-design/SKILL.md) | how Mishka code is written |
| [the `verify` skill](../.claude/skills/verify/SKILL.md) | see a change working as a person would |
| [STRUCTURE.md](STRUCTURE.md) | all our repos and what each is for, and the tree of this one |
| [REVIEW.md](REVIEW.md) | what matters in a review here |
| [contracts.md](contracts.md) | fixed shapes: landing, report, commit, PR, issue, handoff |
| [guardrails.md](guardrails.md) | every check, what runs it and what it catches |
| [../dependency-rules.md](../dependency-rules.md) | where the usage rules of the dependencies are |
| [../usage-rules.md](../usage-rules.md) | for who builds on Mishka CMS Core |
| [../GLOSSARY.md](../GLOSSARY.md) | the words this project uses |
| [../FRICTION.md](../FRICTION.md) | the guesses log |
| [../TODO.md](../TODO.md) | known gaps |
| [../SECURITY.md](../SECURITY.md) | how to report a security problem |
| [../README.md](../README.md) | what a person gets |

## Principles

[principles/README.md](principles/README.md): how we write Elixir in any project, one topic a page: simplicity, libraries, style, data,
errors, processes, telemetry, testing and performance.

## Guides

| Guide | About |
|---|---|
| [agents/working.md](agents/working.md) | clones, tests, browser checks, code to copy, known gaps |
| [agents/words.md](agents/words.md) | words a person reads |
| [agents/ash.md](agents/ash.md) | how Ash is used here |
| [agents/guarded-struct.md](agents/guarded-struct.md) | shapes |
| [agents/generators.md](agents/generators.md) | Igniter, macros, DSLs |
| [agents/extension-wiring.md](agents/extension-wiring.md) | how an extension joins: routes, plugins, the host |
| [agents/admin-pages.md](agents/admin-pages.md) | the admin pages |
| [agents/tables-and-forms.md](agents/tables-and-forms.md) | gervaz |
| [agents/events-and-plugins.md](agents/events-and-plugins.md) | firing and hearing events |
| [agents/writing-a-plugin.md](agents/writing-a-plugin.md) | a plugin's contract, and plugins for other extensions |
| [agents/settings.md](agents/settings.md) | where a value lives, forms two people have open |
| [agents/numbers.md](agents/numbers.md) | totals, overview cards, what waits for a person |
| [agents/visitor-pages.md](agents/visitor-pages.md) | pages of the site and their blocks |
| [agents/mail.md](agents/mail.md) | the door every email goes through |
| [agents/outside-calls.md](agents/outside-calls.md) | keys, secrets, webhooks |
| [agents/jobs-that-run-twice.md](agents/jobs-that-run-twice.md) | retries, crashes and the key of a call |
| [agents/testing.md](agents/testing.md) | the test harness, and how a kit is built |
| [agents/domain.md](agents/domain.md) | glossary and decisions, how to use them |
| [agents/insider.md](agents/insider.md) | watching a running node |
| [agents/recon.md](agents/recon.md) | one question to a running node, the calls of a function |
| [agents/debugging-tools.md](agents/debugging-tools.md) | which tool for which problem: insider, recon, PhoenixReplay, LiveDebugger, Argus |
| [agents/issue-tracker.md](agents/issue-tracker.md) | GitHub issues |
| [agents/triage-labels.md](agents/triage-labels.md) | labels |

## Decisions, guides, history

- [../guides/agent-receipts.md](../guides/agent-receipts.md) and [../guides/media-storage.md](../guides/media-storage.md): the guides of the package.
- [adr/README.md](adr/README.md): the decisions; the template is [adr/adr-template.md](adr/adr-template.md).
- [artifacts/README.md](artifacts/README.md): illustrated guides; none yet.
- [handoffs/README.md](handoffs/README.md): how a handoff is written.
- [handoffs/2027-01-01-every-site-on-one-page.md](handoffs/2027-01-01-every-site-on-one-page.md): what a master on All sites sees of every site on Settings and in the lists
- [handoffs/2027-01-01-signed-in-permissions.md](handoffs/2027-01-01-signed-in-permissions.md): permissions with ash 3.43.2, the Reset of one setting, Escape on the phone menu
- [handoffs/2026-12-28-a-typed-reason-asks.md](handoffs/2026-12-28-a-typed-reason-asks.md): a question that asks why keeps the words typed, and a second Back keeps the question
- [handoffs/2026-12-28-cancel-of-a-file.md](handoffs/2026-12-28-cancel-of-a-file.md): Cancel of a file's edit makes the media form a new upload again
- [handoffs/2026-12-28-one-leave-guard.md](handoffs/2026-12-28-one-leave-guard.md): what a page tells `Leave` of its forms, so an extension needs no guard of its own
- [handoffs/2026-12-27-cancel-and-a-quick-escape-ask.md](handoffs/2026-12-27-cancel-and-a-quick-escape-ask.md): a form's Cancel, an Escape right after typing and the preview window ask too
- [handoffs/2026-12-27-detail-windows-ask.md](handoffs/2026-12-27-detail-windows-ask.md): the windows of a site, a word, the head code and a page's translation ask too
- [handoffs/2026-12-27-ask-before-discarding.md](handoffs/2026-12-27-ask-before-discarding.md): which pages ask before a chosen file or typed words are lost
- [handoffs/2026-12-27-head-code-of-the-picked-site.md](handoffs/2026-12-27-head-code-of-the-picked-site.md): a master with a site picked writes that site's head code
- [handoffs/2026-12-27-needs-of-the-picked-site.md](handoffs/2026-12-27-needs-of-the-picked-site.md): whose site "What needs you", the status card and the sidebar's numbers are about
- [handoffs/2026-12-27-bell-of-the-picked-site.md](handoffs/2026-12-27-bell-of-the-picked-site.md): which notifications the bell, the inbox and "Mark all read" are about
- [handoffs/2026-12-26-a-master-with-a-site-picked-names-a-master.md](handoffs/2026-12-26-a-master-with-a-site-picked-names-a-master.md): a master with one site picked may name an account of no site
- [handoffs/2026-12-26-site-time-zone.md](handoffs/2026-12-26-site-time-zone.md): the time zone of a site, and the clock every time is told on
- [handoffs/2026-12-26-own-sign-in-settings.md](handoffs/2026-12-26-own-sign-in-settings.md): every admin reads and sets up their own two-step sign-in
- [handoffs/2026-12-26-second-factor-messages.md](handoffs/2026-12-26-second-factor-messages.md): two-step sign-in says what is wrong at its box, and counts wrong codes alone
- [handoffs/2026-12-25-a-masters-page-is-asked-about.md](handoffs/2026-12-25-a-masters-page-is-asked-about.md): `cms_core:page:before_create`
  for a master's page too.
