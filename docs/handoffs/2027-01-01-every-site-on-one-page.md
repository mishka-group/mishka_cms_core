<!--
SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A master on All sites sees every site's settings and records

- **Done:** Settings lists, for a master on All sites, what every site has in each section of per-site settings, with Change and Reset
  a row (#285). Notifications, the media library, the activity, the email history and "From extensions" of Head code say or filter by
  the site.
- **Where:** `MishkaCmsCoreWeb.Live.Admin.Components.SiteRows` is the list any admin page may draw;
  `Dashboard.Runtime.SettingsSites` builds its rows from the definitions. Nothing there reads the database: the sites come from
  `SiteState`, the values from `SettingsState`.
- **Who may:** the list exists for `AdminSite.master?/1` with no site picked. A press names a site and a key, which are held to the
  rows drawn and to the user, then `SiteSetting`'s `:master_reset` asks its own policies. `?site=` is read for a master alone.
- **Decided:** one section of a tab at a time, chosen by buttons: a tab with six sections would be six lists.
- **Decided:** a row's own buttons are `actions`, links and commands of the browser included, and `act` runs the rest; Change is one of
  them. A Reset belongs to a value.
- **Decided:** a secret has no Reset in the list: taking one away is "Remove" on the site's own form, as before.
- **Known limit:** the gallery card names a file's site in its folder line (`site_folder`), since the stock card of `mishka_gervaz` has no
  badge.
- **Checks:** `site_rows_test.exs`, `settings_sites_test.exs`, `every_site_lists_test.exs`, `head_code_modal_test.exs`,
  `settings_live_test.exs`.
- **Files for agents:** `CHANGELOG.md`, `FRICTION.md`, `docs/agents/admin-pages.md`, `docs/agents/settings.md`, `usage-rules/api.md`,
  `usage-rules/settings.md` updated. No ADR, no new word.
- **Guessed:** two rows of [../../FRICTION.md](../../FRICTION.md), both of 2027-01-01.
- **Next:** the admin lists of the extensions, each in its own repository.
- **Questions for the owner:** none.
