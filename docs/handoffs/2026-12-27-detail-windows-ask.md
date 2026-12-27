<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The windows of a site, a word, the head code and a page's translation ask before they lose a form

- **Done:** the four windows are kept by `Windows`, and `Leave` holds the ways off their pages. `modal/1` and `DetailModal.shell/1`
  take `request_close`; `Windows` got the kinds `:modal` and `:drawn`, `closed:` and `before_loss/3`.
- **Why it was lost:** both windows of core close in the browser and tell the page afterwards, and no form in them was mounted
  with `notify_dirty`.
- **Decided:** the pages keep these windows and do not move to gervaz's: their head, tabs and buttons are `DetailModal`'s.
- **Decided:** what a page keeps for an open window goes in `closed:`, so every way a window closes ends the same.
- **Decided:** `before_loss/3` decides one message later, as a close does: a change made right before the press counts.
- **Decided:** a row unfolded over a head code entry being typed folds again, asks, and unfolds after Discard.
- **Decided:** "Start from this template" of a plural writes over the box without a question: that is what it says it does.
- **Known limit:** the two lines in `TODO.md`: the preview window of the runtime lists, and a head code row folded by its own caret.
- **Checks:** `detail_windows_ask_test.exs`, `window_press_outside_test.exs`, `head_code_modal_test.exs`,
  `translation_index_test.exs`. Not opened in a browser.
- **Files for agents:** `CHANGELOG.md`, `TODO.md`, `docs/agents/admin-pages.md`, `usage-rules/api.md` updated. No guess, no ADR.
- **Next:** the preview window.
- **Questions for the owner:** none.
