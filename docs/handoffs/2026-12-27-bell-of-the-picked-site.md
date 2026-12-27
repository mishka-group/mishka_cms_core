<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The bell counts and lists the picked site's notifications

- **Done:** `Notify.shown/2` says which notifications a user is shown: a master with a site picked has that site's and those of no
  site, on All sites every one, a site user their own site's. The bell, the inbox (`on_load`) and "Mark all read" read through it.
- **Why it differed:** `Notify.LiveHooks` mounts before `Accounts.AdminSite` hands the page the master as the picked site's admin, so
  the first read had no site and each later one had the picked site only.
- **Decided:** the pick is asked from `AdminSite.chosen/1`, so a page that does not follow the pick shows the same bell. A
  notification of no site stays in sight with a site picked, since no site's bell would show it otherwise.
- **Checks:** `bell_site_test.exs`: load and live, two pages and the inbox, a master on a site and on All sites, a site admin,
  one row read, all read, a `replace_key`.
- **Files for agents:** `CHANGELOG.md` updated. No guess, no ADR, no shared file.
- **Next:** nothing.
- **Questions for the owner:** none.
