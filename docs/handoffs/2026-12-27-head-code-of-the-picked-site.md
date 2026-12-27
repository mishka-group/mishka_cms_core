<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A master with a site picked writes that site's head code

- **Done:** the Pages screen shows "Head code" to a master who picked a site in the top bar. They read and write the picked
  site's entries through `HeadCode`'s new `create`, `update`, `destroy`, `unarchive` and `permanent_destroy`, which take a tenant.
  The window says whose entries it shows.
- **Why it was missing:** `HeadCodes.writes?/1`, the policies and the actions asked for an actor with no `site_id`, and
  `AdminSite` hands such a page the master as the picked site's admin.
- **Decided:** an entry is always one site's; there is none of the platform. On All sites the rows name their site.
- **Decided:** `Accounts.Checks.Master` says who acts and the tenant says where, so the last policy (`site_id` of the actor) keeps
  the picked master to that site. Nobody of a site writes one, whatever they hold, as before.
- **Decided:** the tenant actions carry the usual names, since the activity log names a change by its action. An agent of a site's
  account is told of them now, and refused; their descriptions say so.
- **Checks:** `head_code_test.exs` (the picked site, another site under either tenant, no section, a site's admin),
  `head_code_modal_test.exs` (the button, whose entries, add and edit, another site's entry).
- **Files for agents:** `CHANGELOG.md` updated. No guess, no ADR, no migration.
- **Next:** nothing.
- **Questions for the owner:** none.
