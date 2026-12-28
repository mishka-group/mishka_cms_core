<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A question that asks why keeps the words typed

- **Done:** Cancel and Escape of `Ask` with `reason:` open "Discard your changes?" over the question while words stand in its box. The
  question under it stays drawn with the words (`over:` of the question on top) and hears no Escape meanwhile.
- **Decided:** a question with a `cancel_event:` runs that event as before, since its Cancel is an answer of its own. An empty box, or
  one with spaces alone, closes at once.
- **Done:** the count of a record page's tab, and the `title` and `aria-label` of a sidebar count, go through `Localized.number/2`.
- **Second Back while the question is open:** the browser half is `PbLeaveGuard` in `mishka_cms_builder`, which now keeps the page. Here
  only the words of `Leave` changed; an address that still opens under the question takes it along, as before.
- **Checks:** `windows_test.exs`, `ask_test.exs`, `leave_test.exs`, `record_page_test.exs`, `sidebar_realtime_test.exs`. Not opened in a
  browser.
- **Files for agents:** `CHANGELOG.md`, `docs/agents/admin-pages.md` updated. No guess, no gap, no ADR.
- **Next:** nothing.
- **Questions for the owner:** none.
