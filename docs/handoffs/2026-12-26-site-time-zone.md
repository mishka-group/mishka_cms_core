<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A site has a time zone

- **Done:** the setting `site.time_zone` ([#255](https://github.com/mishka-group/mishka_cms_core/issues/255)), its list with a
  search on the settings page, the zone a new site is offered, and `MishkaCmsCore.Runtime.TimeZones`. `MishkaCmsCore.Localized`
  tells every moment on the clock of the process's site, so every time of the core goes through one place.
- **How a process knows its site:** `Layouts.Nav` and `Accounts.AdminSite` name it on an admin page, `Translations.put_site/1`
  on a public one, `LiveViewHelpers.carry_into_tasks/0` hands it to tasks. A job names it with `TimeZones.using/2`.
- **Decided:** the site is kept in the process, not its zone, so an open page follows a change. The settings page and the
  dashboard's home show a master the Global clock, as they show every site. No SQL names a zone: the zone names of a database
  come from its operating system, which may lack the older names CLDR uses (`Asia/Calcutta`), so days are summed from quarters of
  an hour. A stored zone nobody knows leaves the times in UTC.
- **Checks:** `time_zones_test.exs` (two sites, both changes of summer time, midnight left out and told twice),
  `settings_live_test.exs`, `site_index_test.exs`, `dashboard_home_test.exs`, `admin_site_test.exs`, `admin_hooks.test.js`.
- **Files for agents:** `docs/agents/admin-pages.md`, `usage-rules/settings.md`, `usage-rules/api.md`, `GLOSSARY.md`, `TODO.md`,
  `CHANGELOG.md` updated. No guess, no ADR, no shared file.
- **gervaz:** `MishkaCmsCore.Application.put_gervaz_time_zone/0` fills its `:time_zone` hook
  ([gervaz#94](https://github.com/mishka-group/mishka_gervaz/pull/94)) at boot. gervaz reads it from 0.0.17 on; with an older one
  nothing changes, and one test of `time_zones_test.exs` is skipped.
- **The first site:** `MishkaCmsCore.Install.Bootstrap` takes `:time_zone`; the installer's page of the host sends it.
- **Next:** the line of `TODO.md` that names #255. An extension that shifts a time by hand can stop.
- **Questions for the owner:** none.
