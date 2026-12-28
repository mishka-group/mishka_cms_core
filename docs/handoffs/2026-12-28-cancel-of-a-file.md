<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Cancel of a file's edit in the media library makes the form a new upload again

- **Done:** Cancel and its Discard take the file out of the form. Escape presses that Cancel while the focus is in the form.
- **Why it stayed:** the media form was the one form without the `on_cancel` hook. gervaz tells the page of a Cancel only where the
  hook is, and an edit without it opens its record again. Nothing on the page heard an Escape for the form.
- **Decided:** Escape counts only with the focus in the card. The form stands in the page beside the gallery and its windows, so an
  Escape in the search or in a window is not its own. The Edit button puts the focus there.
- **Decided:** a test fails for every form that names `CancelAsks` without the hook.
- **Checks:** `unsaved_changes_test.exs`, `cancel_asks_test.exs`. Not opened in a browser.
- **Files for agents:** `CHANGELOG.md`, `docs/agents/admin-pages.md`, `usage-rules/api.md` updated. No guess, no ADR.
- **Next:** nothing.
- **Questions for the owner:** none.
