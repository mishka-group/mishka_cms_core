# Guardrails

The full gate is `mix ci` (it runs in the test env; the steps are the `ci` alias of `mix.exs`). CI on GitHub
(`.github/workflows/ci.yml`) runs most of the same steps as separate jobs through the shared Mishka workflow, and the JS tests (see
`.claude/skills/mishka-ci/`). No rule a tool holds is repeated in `AGENTS.md`.

One-time per clone: `git config core.hooksPath .githooks`.

| Step | Tool | Catches |
|---|---|---|
| Dangerous git | `.claude/hooks/block-dangerous-git.sh` | push, hard reset, clean, forced branch delete by an agent. It matches text: the rule is what holds |
| Not to be undone | `permissions` in `.claude/settings.json` | a forced push, a lost stash, a Hex release, an edit of a generated migration, a read of a `.env` file; a PR merge asks |
| Commit hook | `.githooks/pre-commit` | format and `credo --strict` on staged files |
| Push hook | `.githooks/pre-push` | says how far the branch is behind `master`, and that code changed with no test; it never stops a push |
| Audit | `mix hex.audit`, `mix deps.audit`; the first also daily (`.github/workflows/hex-audit.yml`) | retired or vulnerable packages |
| Compile | `mix compile --warnings-as-errors` | every warning |
| Format | `mix format --check-formatted` | style drift |
| Lint | `mix credo --strict` (with `ex_slop` and `jump_credo_checks`, `.credo.exs`) | bugs, smells, patterns written by habit |
| Patterns | `mix mishka_cms_core.credence` (`test/support/mix/tasks/`) | code that works but is written the slow or roundabout way |
| Security | `mix sobelow --config` (`.sobelow-conf`) | unsafe code and config |
| Types | `mix dialyzer` (exceptions in `.dialyzer_ignore.exs`, each with its reason) | wrong shapes |
| Copies | `mix ex_dna --max-clones 91`: the clones there are, and no new one | copied code |
| Tests | `mix test`, in CI on four partitions | behaviour |
| JS tests | `bun run test` in `assets/` (vitest), in CI | the hooks of the admin |
| Licenses | `reuse lint`, by hand before a push; `.github/workflows/reuse.yml` runs only when somebody starts it | a file with no SPDX header or entry |

**What the first two rows do not hold.** Both match the text of a command, not what it does: a script, an
alias or `git -C <dir> push --force` passes, and an `Edit`
rule does not see a program that writes the file itself, nor a `Read` rule a `grep -r` or a script that prints it. They stop a slip. What must hold whoever runs
it needs branch protection on GitHub. A command that is refused goes to the owner, never to another
spelling. The settings count only in a session started at the root of this repo.

## Project checks

Rules no general tool knows become tests here. A `FRICTION.md` row seen twice becomes one.

| Check | Where | Catches |
|---|---|---|
| The files for agents are true | `test/mishka_cms_core/agent_files_test.exs` | a hard rule taken out, renamed or renumbered; a page under `docs/` the index cannot reach, an ADR missing from the list or a heading, a number used twice, a link or path to nothing; `AGENTS.md` over 2,600 words, a page of `docs/principles/` over 600 or without its line |
| Who may do what | `test/mishka_cms_core/accounts/surface_matrix_test.exs`, `access_permissions_matrix_test.exs` beside it | a permission that opens more than its surface or area |
| A setting stays in its site | `test/mishka_cms_core/settings_multitenancy_test.exs` | a read or write of a setting that reaches another site |
| A table asks the policies | `test/mishka_cms_core/runtime/gervaz_table_authorization_test.exs` | rows or actions of an admin table its reader may not have |
| A failing plugin is not a yes | `test/mishka_cms_core/event_cannot_run_test.exs` | a gate that opens when its event cannot run |
| Every plugin is supervised | `test/mishka_cms_core/application_test.exs`, `plugin_registrations_test.exs` beside it | a plugin left out of `plugins/0`, which never registers |
| Refusals are translated | `test/mishka_cms_core/refusal_msgids_test.exs` | a refusal whose sentence is no message of the errors domain |
| The dev generators are whole | `test/mishka_cms_core/dev/generator_names_every_attribute_test.exs` | an attribute of an action no generator names, so its value is made up |

## Checks worth having here

Each one stands in an extension: copy its shape when this project has what it guards, and give it a line in the table
above. Paths are of the public repos.

| Check | See | Catches |
|---|---|---|
| One site never sees another | `mishka_commerce/test/mishka_commerce/tenant_test.exs`, `mishka_automation/test/mishka_automation/cross_site_test.exs` | for every resource of the domain: a read, a count or a get that answers a row of another site; a create or update that names another site's record; a master who does not see both on All sites |
| No answer tells a visitor what is hidden | `mishka_commerce/test/mishka_commerce/visitor_leaks_test.exs` | in every resource a visitor's read reaches: a relationship to hidden fields that can be filtered or sorted through; a hidden or sensitive field that can be asked about; a field only a `select` keeps back; a public aggregate over rows that person may not read. A visitor's filters and sorts, JSON:API's too, are sent and must be refused |
| Every resource has its authorizer | `mishka_commerce/test/mishka_commerce/authorizers_test.exs` | a resource with no policies; a `system_` action a person passes |
| The schema is what the resources say | `mishka_commerce/test/mishka_commerce_test.exs` | a table or a column that drifted from its resource; a job in a queue the extension does not declare |
| A failure is written down with nothing of a person | `mishka_commerce/test/mishka_commerce/safe_failures_test.exs` | an exception's message or an `inspect` in a log, outside the one module that logs failures |
| A plugin runs only through the runner | the same file | a `Hook.call` on an event of ours, or on a computed name |
| A map with known keys is a guarded_struct | `mishka_commerce/test/mishka_commerce/code_design_test.exs` | an attribute of type `:map` that no `guardedstruct` checks, and a `defstruct`, outside the exceptions named there |
| The code follows the design skill | the same file | a telemetry event outside `[:mishka_cms, :cms_core_<area>]`; `Ecto.Query` or `authorize?: false` in `mishka_cms_core_web`; `validate present([a, b])`; a text in another language than English; a query of `data_layer_query` that names no site; a new comment above a `defp` (a file counts the old ones, and only gets shorter) |
| Every table and form is mishka_gervaz's | `mishka_commerce/test/mishka_commerce_web/no_hand_markup_test.exs` | a `<table>`, `<form>`, `<.form>` or `<input>` written by hand outside the adapter, templates and field types |
| Every page mounts gervaz | `mishka_commerce/test/mishka_commerce_web/routes_test.exs` | an admin route whose page has no gervaz table or form and does not say why |
| A table shows and runs no more than gervaz allows | `mishka_commerce/test/mishka_commerce_web/templates/gate_test.exs` | a column, filter, action or field shown to who may not see it; a hidden action run by an event sent by hand; a table without the gate |
| The menu is the one of the plan | `mishka_commerce/test/mishka_commerce/areas_test.exs` | an entry under another parent, in another order, or a page with none |
| A permission name is written whole | `mishka_automation/test/mishka_automation/permission_names_test.exs` | a name glued from pieces, which no search finds |
| A notice reaches the right people | `mishka_automation/test/mishka_automation/decisions/card_notices_test.exs` | a notice that misses one of the people it is for (by name, role or permission), or reaches someone else or someone of another site |
| A `# TODO` has its line | `mishka_automation/test/mishka_automation/todo_lines_test.exs` | a gap nobody tracks |
| Every plugin point is probed | `mishka_automation/test/mishka_automation/plugin_points_test.exs` | an event nothing fires, or whose answer nobody reads |
