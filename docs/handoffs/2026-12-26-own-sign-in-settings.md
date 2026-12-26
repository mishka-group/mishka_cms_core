<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Every admin reads their own sign-in settings

- **Done:** the cards "Two-step sign-in" and "Recovery codes" read the signed-in account through `:read_current_user`
  (`Accounts.SecondFactor.own_account/1`). They read it through `:read`, which answers holders of the user area only. No policy
  changed.
- **Looked at too:** nothing else an ordinary person sees reads their own account through `:read`: the API's change and set of a password
  already use `:read_current_user`, the auth extensions read no account. `GET /v1/auth/user/:id` still answers holders of the
  user area only; a person's own account is `GET /v1/auth/user/me`.
- **Also:** a setting that could not be read waits one full round before it is read again (`Runtime.States.SettingsState`).
- **Checks:** `two_factor_test.exs` as persons who do not hold the user area and as one with no role, on a site that requires two-step
  sign-in too; `settings_state_test.exs`.
- **Files for agents:** `CHANGELOG.md` updated. No new word, no guess, no ADR, no shared file.
- **Next:** nothing.
- **Questions for the owner:** none.
