<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A master with a site picked names an account of no site

- **Done:** `shared?: :master` of `SameSiteReference` asks `Accounts.AdminSite.master?/1`. It asked
  `Accounts.Helper.master_user?/1`, which takes a master with a site picked in the top bar for somebody of that site.
- **Who gains:** the Blog's blogger profile (`user_id`), the one resource outside the core that uses the option.
- **Checks:** `site_references_test.exs`: a master on All sites, with this site and with another one picked; persons of two sites who
  hold everything, with and without `authorize?: false`; nobody of another site.
- **Files for agents:** `CHANGELOG.md` updated. No new word, no guess, no ADR, no shared file.
- **Next:** nothing.
- **Questions for the owner:** none.
