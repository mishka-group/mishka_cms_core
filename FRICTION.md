# Friction log

A row for every guess, or every missing tool to see the real result. **Rows are never deleted**: closing a row fills
the last column with what catches it now, one of:

- `check:<name>`: a step in `mix ci`, a CI job, or a test
- `skill rule`: written in `AGENTS.md` or a skill
- `helper:<name>`: a test helper (its doc says what it does not prove)
- `decided`: a design choice, written where the code is
- `open`: nothing yet. An `open` row seen twice must become a `check`.

| Date | What was missing or guessed | Where | How it is caught now |
|---|---|---|---|
| 2026-12-25 | A `master_` twin written without the before hook of its action: a plugin's rule about new pages never saw a master's | `Runtime.Page` `:master_create` | fixed; check:site_references_test, plugin_hooks_test |
| 2027-01-01 | A policy told a load from a filter by `context.private.loading_relationships?`, a private mark of Ash that 3.43.2 removed: nobody's permissions were read | `Accounts.Checks.AccountWithheld` | fixed; skill rule (`docs/agents/ash.md`); check:user_account_fields_test |
| 2027-01-01 | The stock gallery card of `mishka_gervaz` has no place for a badge, so a file's site is named in its folder line (`site_folder`) | `Runtime.Media` | check:every_site_lists_test; a slot on the card belongs in gervaz |
| 2027-01-01 | `SiteRows` is no gervaz table: its rows are the sites in memory, with or without a record, and a gervaz table lists records | `Components.SiteRows` | decided, in its moduledoc |
