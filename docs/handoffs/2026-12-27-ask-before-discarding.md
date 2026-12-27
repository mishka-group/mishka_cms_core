<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The Media Library and the Redirects page ask before they lose a form

- **Done:** both pages keep their form windows with `Windows`, and the new `MishkaCmsCoreWeb.Live.Admin.Leave` holds the ways off
  the page. The library's upload form, inline on the page, counts through `Windows.attach(inline: ["media_form"])`.
- **Why it was lost:** the pages drew their forms in the plain `modal/1`, which closes in the browser and asks nobody, and nothing
  watched a link.
- **Decided:** a link that changes only the page's own query (another folder, the next page) asks nothing while no window holds
  changes, since the upload form stays drawn with its file.
- **Decided:** the browser's half is `PbLeaveGuard` of the admin's bundle, as in the extensions; no second hook.
- **Decided:** the name in "A file named ... is in Media Manager already" is the one the library keeps (`Media.upload_name/1`),
  so a search there finds it.
- **Known limit:** with `mishka_gervaz` 0.0.17 a file the form refused still counts as chosen until it is taken off; the version after
  it counts it as nothing.
- **Checks:** `unsaved_changes_test.exs`, `media_folders_test.exs`, `content_media_chooser_test.exs`.
- **Files for agents:** `CHANGELOG.md`, `TODO.md`, `docs/agents/admin-pages.md`, `usage-rules/api.md` updated. No guess, no ADR.
- **Next:** the three windows in `TODO.md`.
- **Questions for the owner:** none.
