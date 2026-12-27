<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Cancel, a quick Escape and the preview window ask before they lose a form

- **Done:** `Windows.ask_close/2` sends what the focused field holds before it asks to close (`send_typing/2`). A form that names
  `CancelAsks` asks on its own Cancel, every form of core does. The preview window of the runtime lists and the windows of Users
  and Permissions are kept by `Windows` and `Leave`.
- **Why a quick Escape lost it:** LiveView holds a `phx-debounce` change until its time is up or its field loses the focus, and
  Escape takes the focus from nothing. A dispatched `blur` lets it go, and the field keeps the focus. gervaz's own window did so
  already; `modal/1`, `DetailModal.shell/1` and the code and rich-text editors did not.
- **Decided:** the page asks on Cancel, not the form. A question of the form's own would be the second one on an Escape, which
  every window of the page hears.
- **Decided:** Discard after Cancel starts the form over and tells the page `{:form_cancelled, resource}`; the form's `on_cancel`
  hook is not run. A JS command on Cancel runs before anybody is asked, so the head code row folds from the page now.
- **Decided:** the Code tab's editor is no gervaz form: `PreviewHelpers` compares it with what it was opened with.
- **Decided:** a create that goes on to the visual editor draws the page closed first, since a browser that still sees changes
  asks before it leaves.
- **Known limit:** the two lines in `TODO.md`: a head code row folded by its own caret, and a draft saved in another tab over
  typed code.
- **Checks:** `windows_typing_test.exs`, `detail_windows_ask_test.exs`, `unsaved_changes_test.exs`,
  `window_press_outside_test.exs`, `pb_code_editor.test.js`. Not opened in a browser.
- **Files for agents:** `CHANGELOG.md`, `TODO.md`, `docs/agents/admin-pages.md`, `usage-rules/api.md` updated. No guess, no ADR.
- **Next:** nothing.
- **Questions for the owner:** none.
