<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# What needs you, the status card and the sidebar's numbers are about the picked site

- **Done:** `Accounts.AdminSite.as_chosen/1` answers a user as a page that follows the pick has them, with no query.
  `Layouts.Nav` hands that user to `"topbar:needs"`, `"sidebar:status"`, `"sidebar:status:card"` and `Sidebar.counts/1`, as the
  page opens and on each refresh.
- **Why it differed:** `Nav` handed them the page's user, who is the picked site's admin only on a page with
  `on_mount AdminSite`; on the dashboard and the inbox a master counted every site.
- **Decided:** what belongs to no site (a job that names none) is told on All sites and not with a site picked, as the pages that
  follow the pick did and as `Activity.Sources.Oban` counts for a site's admin. It is not lost: All sites tells it. The bell's
  notifications of no site do stay in sight on a pick, since they are one person's.
- **Decided:** `"topbar:items"`, `"topbar:bands"`, `"topbar:status"` and `"topbar:search"` keep the page's user, since they
  belong to the page. `site` of the user is loaded only where the page loaded it.
- **Checks:** `needs_site_test.exs`: a page that follows the pick, the dashboard and the inbox; a site picked, All sites, a
  site admin; as the page opens and after a change of the picked site and of another. `admin_site_test.exs`: `as_chosen/1`.
- **Files for agents:** `CHANGELOG.md` updated. No guess, no ADR, no shared file.
- **Next:** nothing.
- **Questions for the owner:** none.
