<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A master's new page is asked about

- **Done:** `Runtime.Page` `:master_create` fires `cms_core:page:before_create`, as `:create` does. `meta.site_id` is the
  site the master named. The layout and the language group are checked after the plugins, as in `:create`.
- **Looked at too:** the twins of `Accounts.User` that create, invite and update already fire `before_save`. No other action of
  the core with a before hook has a `master_` twin without one.
- **Checks:** `plugin_hooks_test.exs` and `site_references_test.exs`, which runs each plugin swap for both actions.
- **Files for agents:** `usage-rules/events.md`, `docs/agents/events-and-plugins.md`, `CHANGELOG.md` and `FRICTION.md` updated.
  No new word, no ADR, no shared file.
- **Next:** Mishka Blog's `BlogPost` `:master_create` has the same gap, for `blog:blog_post:before_create`; it is Blog's change and
  needs `event:` of the hook, which Hex has with this version.
- **Questions for the owner:** none.
