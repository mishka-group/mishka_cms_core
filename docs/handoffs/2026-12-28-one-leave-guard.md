<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# One guard for the way off an admin page

- **Done:** `MishkaCmsCoreWeb.Live.Admin.Leave` does what Mishka Automation's own guard did beside it, so Automation can call this one:
  `attach/2` with `params:`, `changed?:` and `discarded:`, `open/2`, `forget/1`, `let_go/1`, and `back?` of `guard/1`. `UrlNames` got
  `others:`.
- **Decided:** a page that names no `params:` is as it was: another query of the same path asks over an open window alone. With
  `params:` the page has said what takes a form away, so an address that keeps them asks nothing, over a window too.
- **Decided:** the path counts with the parameters, read from the address itself and not from the route's params.
- **Decided:** a page with its own `changed?:` knows what is drawn, so a new address takes no inline form off there.
- **Decided:** Discard goes through `Windows.discard/2`: it is `close/2` for a page without `start_over:`, which no page of core has.
- **Decided:** `others:` takes gervaz's name of the parameter from the page, so a new one of gervaz's `url_sync` needs no change here.
- **Checks:** `leave_test.exs`, `url_names_test.exs`, `unsaved_changes_test.exs`, `detail_windows_ask_test.exs`. Not opened in a browser.
- **Files for agents:** `CHANGELOG.md`, `docs/agents/admin-pages.md`, `usage-rules/api.md` updated. No guess, no gap, no ADR.
- **Next:** Automation calls it once a release with it is on Hex; the guards of the blog, the documents and the migration can too.
- **Questions for the owner:** none.
