<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Permissions with ash 3.43.2, the Reset of one setting, Escape on the phone menu

- **Done:** a signed-in person has their permissions and site with ash 3.43.1 and 3.43.2. One setting has its own Reset. Escape closes
  the phone menu and gives the focus back.
- **Why nobody could open the admin:** `AccountWithheld` told a load from a filter by `context.private.loading_relationships?`. Ash
  read that key nowhere itself and removed it in "chore: cleanup dead code" (`0cbdaf13`), so every load counted as a filter and was
  refused. Not a fault of Ash: the key was private.
- **Decided:** the check's own mark is set by a preparation of `Permission` and `Site`. A load names the account in `accessing_from`
  before the preparations run (documented in Ash's actions guide, tested there); a filter, a sort and an aggregate name it after.
  If Ash changes that, a load shows too little or a test of this file's filters fails.
- **Decided:** on a site the Reset of one setting writes at once after its confirm, as the tab's does; in Global it fills the
  default in for Save. It is drawn only while there is something to reset.
- **Known limit:** a relationship of an extension that goes `through:` an account's `site` or `permissions` would count as a load. None
  does.
- **Checks:** `user_account_fields_test.exs` with both versions, `settings_live_test.exs`, `topbar_phone_test.exs`. Not opened in a browser.
- **Files for agents:** `docs/agents/ash.md`, `FRICTION.md`, `CHANGELOG.md` updated. No new word, no ADR.
- **Next:** the `mix.lock` of each repo may take ash 3.43.2 once it has a core with this change.
- **Questions for the owner:** none.
