<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Two-step sign-in says what is wrong at its box

- **Done:** the code box of the security cards is one component, `SecurityCards.code_field/1`: its label, its error under it, its
  buttons. The line at the top of a card is only for what the card did.
- **Done:** a right code, of the app or a recovery code, starts the count of `security.totp_per_account` again
  (`Accounts.AuthRateLimit.forget_codes/2`). A code used before clears nothing.
- **Done:** a new authenticator is confirmed only while none is set up. The rule is in the write of `confirm_setup_with_totp` and in its
  policy; a code is spent only while its authenticator is set up.
- **Done:** each empty field of a new runtime record has its own sentence (`present` with a `message`, one field each). A list in
  `present` words the refusal for a programmer, so a create action a person fills in names its fields one by one.
- **Done:** the row boxes of the runtime tables name the record (`Runtime.Helpers.short/1`), the bulk boxes the count. The bulk ones are
  gervaz's question window, whose title is a function of the count: a `confirm` text cannot say it when the table does not know it.
- **Looked at too:** turning off, an admin's turn-off, using and making recovery codes and starting a setup ask the account as stored, so
  they needed no change of their own.
- **Checks:** `second_factor_test.exs`, `two_factor_test.exs`, `empty_fields_test.exs`, `confirm_names_test.exs`.
- **Files for agents:** `CHANGELOG.md` and `usage-rules/settings.md` updated. No ADR, no shared file.
- **Next:** nothing.
- **Questions for the owner:** none.
