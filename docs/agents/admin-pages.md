# Admin pages: how they are built, and what goes to the core

Every admin page of the core and of the extensions follows one shape. Read this before
building or changing one here. The tables and forms on it:
[tables-and-forms.md](tables-and-forms.md). Its numbers: [numbers.md](numbers.md).

The pages of the core are under `lib/mishka_cms_core_web/live/admin/dashboard/`, on these paths below `/admin/dashboard`:

| Path | Folder | Permission `admin:dashboard:…` |
|---|---|---|
| `/` | `home/` | any page of the dashboard |
| `/runtime/pages`, `/layouts`, `/components`, `/error-pages`, `/js-hooks`, `/stylesheets`, `/redirects`, `/translations`, `/medias`, `/sites` | `runtime/<record>/` | `runtime:page`, `runtime:layout`, `runtime:component`, `runtime:error_page`, `runtime:js_hook`, `runtime:stylesheet`, `runtime:redirect`, `runtime:translation`, `runtime:media`, `runtime:site` |
| `/runtime/activity` | `activity/` | `runtime:activity` |
| `/account/users`, `/account/permissions` | `account/user/`, `account/permission/` | `user`, `permission` |
| `/notifications` | `notification/` | the person's own |
| `/settings` | `runtime/settings_live.ex` | `setting`, or the permission a setting names |

`runtime/redirect/` is the plainest list with a form; `runtime/page/` has drafts, versions, previews and languages.

Pages of the extensions worth reading, in the `__extensions/` folder of the CMS checkout:

- a plain list page: `mishka_document/lib/mishka_document_web/live/admin/dashboard/tag/` with its
  resource, and `mishka_blog/lib/mishka_blog/resources/tag.ex`;
- a list with a custom look: `mishka_blog/lib/mishka_blog_web/templates/post_card.ex` and
  `mishka_document/lib/mishka_document_web/templates/issue_card.ex`;
- a list and its one-record page: `products/` and `product/` of
  `mishka_commerce/lib/mishka_commerce_web/live/admin/dashboard/`;
- a page of numbers: `mishka_blog/lib/mishka_blog_web/live/admin/dashboard/analytics/` and the widgets
  in `mishka_blog/lib/mishka_blog/dashboard/widgets/`.

## The shape

- **The resource declares the table** in its `mishka_gervaz do table … end` block: `identity`,
  `source` (`read {:master_read, :read}`, `preload master: [:site]`), `columns`, `filters`,
  `bulk_actions`, `realtime`, `pagination`, `url_sync`, `empty_state`, `error_state`, and
  `presentation do template …; ui_adapter MishkaCmsCoreWeb.UIAdapters.Admin end`. An adapter of an extension's own
  overrides only what the design's icons and buttons need.
- **A look the stock template cannot draw is a custom gervaz table template**
  (`MishkaGervaz.Table.Behaviours.Template`: `render/1`, `render_item/1`, `render_empty/1`,
  `render_loading/1`, ending with `Templates.Shared.render_overlays/1`). A second view is a second
  template in `switchable_templates`. Rows, cards, lanes, a grouped list, a stream, a grid that is typed in, step cards: each
  is one module in `mishka_commerce/lib/mishka_commerce_web/templates/`.
- **A table that switches looks draws a row and a card with the same tag** (`<div>`): LiveView empties a stream row whose
  id comes back with another one.
- **A page with cells typed in and saved together** asks before leaving while something is typed
  (`templates/edit_grid/leaving.ex` there).
- **LiveView does not patch the value of the box the cursor is in, nor right after it left.** The server cannot say what such a box
  shows. So a grid never changes a box by itself: the cell says "Now it is 13.00." with "Show it", and a save compares with what
  the box showed. A box that must say something else gets a new `id`.
- **A filter no control shows is `visible` for everybody**, with a line over the list that says what is filtered: gervaz drops a
  filter that is not visible from the address.
- **Every table is behind a gate of its own look**: a custom template hides what gervaz's stock one hides, and a hook refuses
  the same action when its event is sent by hand (`events do hooks … end`, as
  `mishka_commerce/lib/mishka_commerce_web/templates/_gate_hooks.ex`). A test fails on a table without it. The resource's policies
  stay the first lock.
- **Row buttons need their room**: the column of the buttons is 130px, enough for one with a word. A table with
  more says so in `row_actions do actions_layout do width "216px" end`, or keeps the one people press most and puts the
  rest in a `dropdown`. Look at it in a right-to-left language too.
- **The page is thin**: `use MishkaCmsCore.ExtensionLiveView`, the core's site pick on mount
  (`on_mount MishkaCmsCore.Accounts.AdminSite`), URL state through
  `MishkaGervaz.Table.Web.UrlSync.decode/3` into `@url_state`, the table as
  `<.live_component module={MishkaGervaz.Table.Web.Live} …>`, toasts through `MishkaGervaz.Toast`.
- **Sites:** a master picks the site in the core's top bar switcher
  (`MishkaCmsCore.Accounts.AdminSite`); on one site the page acts as that site's admin, on All
  sites it shows every site's rows, and each row then shows its site (a Site cell visible only to a
  master). A form that makes something starts with the site.
- **Live:** the table's `realtime` follows its resource (`<prefix>:created | :updated |
  :destroyed`, the blog's convention) and `also` the resources that change its rows; a broadcast for a row not on screen
  refreshes only the counts. A page never spells a topic by itself.
- **Bulk and row actions:** gervaz `bulk_actions` call the resource's update actions (bulk-ready
  code interfaces); a confirm comes first where it cannot be undone. A final action has no Undo (AGENTS.md, rule 28).

### A final action

Hard rule 28 in full. **A final action has no Undo**: an email sent, a permanent delete of an archived record, a site purged. Its confirm
says that it cannot be undone, and its toast offers no Undo. A change that can be taken back has an Undo, and
that Undo takes back only its own change.

## Places a plugin fills

The mechanism for parts of a page is ours and every extension uses it:
`MishkaCmsCoreWeb.Live.Admin.PageParts`, on the mishka_installer event `"dashboard:page_parts"`. A page
draws its own tabs, columns and actions through the same call, so ours and a plugin's are one thing:

```elixir
tabs = PageParts.all("my_extension.record", :tab, %{actor: user, site_id: site_id, record: record})
tab = RecordPage.tab(tabs, params)          # ?tab=, an unknown one opens the first
PageParts.count(tab, record)                # the number beside it
PageParts.handle(actions, key, socket, params)  # an action pressed
<PageParts.part part={tab} id={"tab-" <> tab.key} record={record} context={context} />
```

- A part is `PageParts.Part` (a guarded_struct): `key` (an extension's starts with its name and a dot), `label`
  (`gettext_noop`), `order`, `permissions` (any one is enough), `component` or `render`, `count`,
  `shown?`, `loads`, `handle`, `area`, `icon`, `tone`.
- A malformed part is dropped and logged; a part the person lacks the permissions of is not drawn. A place with no part
  draws nothing.
- The kinds of slot in use: `:tab`, `:header_action`, `:menu_item`, `:fact`, `:panel` (`area` left or right), `:banner`,
  `:column`, `:filter`, `:row_action`, `:card_action`, `:section`.
- Orders leave gaps (10, 20, 30), so another package can stand between two of ours.
- A plugin's button may have no look of its own: the page answers its event and runs the part's `handle`, or the page stops at
  the first press.
- A plugin proves itself with `use MishkaCmsCore.Test.PagePartsCase, plugin: …, page: …, kind: …`.

A **tab** is a LiveComponent given `record` and `context`; it reads its blocks with `assign_async` and
`Panel.panel`, and the page hands it `retry: key` for a block's "Try again" and `changed: true`
when its record or the rows under it change.

### A part of the Settings page

A tab a plugin adds to the CMS's Settings page is an answer on `settings:panels`
(`MishkaCmsCoreWeb.Live.Admin.Components.SettingsPanels`). What follows is how an extension with a settings page of its own does it
(mishka_commerce): a part is a LiveComponent on the page's `:section` slot. The page hands it every message it does not
answer itself as `send_update(component, id: "settings-section", heard: message)`: its gervaz
forms' and tables' messages and the broadcasts its table follows. A part asks a question with
`send(self(), {:settings_ask, confirm, fun})` and opens or closes a window it draws with
`send(self(), {:settings_window, :open | :close, id})` (`MishkaCmsCoreWeb.Live.Admin.Windows`, so
closing a window whose form holds changes asks first). A part whose form sits on the page, not in a
window, adds its form id's prefix to the page's `Windows.attach(outside: [...])`.

An area adds a card, a tile that links elsewhere, or a switch, each through the same slots, and a refused button says why. How a
value is kept: [settings.md](settings.md).

## A choice drawn again

`segmented/1` and any `for` of HEEx reads the assign inside its body, never in a second generator
(`for option <- @options, on? <- [option == @value]`): that one is drawn again only when `@options` changes.

## The keyboard stays where the person is

- A row's button that opens a form of the page opens the window in the browser, from the
  button, and closing gives the keyboard back to it (`mishka_commerce/lib/mishka_commerce_web/templates/actions/`). A window
  opened from the server, for a bulk action, has no button to go back to.
- A change to rows a table shows asks for those rows alone by id. `gervaz_refresh: true` draws all rows anew and takes the
  keyboard away; keep it for a new row or another order.
- A card's root takes the `id` its template gives it, and a button of a row has one, or a row drawn again is another
  element to the browser.
- A card that leaves with the button that was pressed hands the keyboard on to the next one.

## A record page

An extension's page of one record is drawn on `MishkaCmsCoreWeb.Live.Admin.RecordPage`:
`frame/1` (trail, title, pills, buttons, the "More actions" menu, the underline tabs from `tab_links/4`), and `not_here/1` for a
record the person may not read or that is gone. Its address comes from a function of the extension's `Routes`
(`record_path/1`); no page adds a route or a menu entry of its own outside `Routes` and `SidebarMenu`.

A record that moves is read once for the page, its blocks are worked out from that read without another query, and every live
burst is read once with `LivePage.soon/2`, plus the lines after the last one it holds. The model is `Runs.Show` of
mishka_automation.

## A list and its one-record page

| Need | How, and where it is in mishka_commerce |
|---|---|
| Tabs, tiles, ready views and the foot from one count | one `counts/1` of the area, given by the state filter's counts (`Catalogue.counts/1`) |
| What a line says, in a fixed number of queries | one batched calculation (`Catalogue.Calculations.Listed`) |
| One set of filters for two tables | a fragment (`ProductFilters`) with the same `url_sync` prefix in both |
| A page key in the address beside the table's | `preserve_params [:grid]` in `url_sync` |
| Changes to many rows with an Undo, each in its own site | `Parts.Catalogue.Moves` |
| A page that is no menu entry | an item with `nav: false` and `mark:`; without it the core refuses the page |
| A button to a page that is not built yet | a function that answers `nil` until its route is there (`Shared.Pages.path/2`) |
| The number in the menu | a notifier and an `@reboot` action (`Catalogue.Notifiers.CountProducts`); a plain tone is no badge on a phone |
| A menu at the end of a row | `actions_layout do dropdown [:more] end` |

One table that two pages draw is one module, given its parts once on mount, the names of its address keys and the filter row
as a slot: `mishka_automation/lib/mishka_automation_web/run/table.ex`.

**A file a page hands the browser** is the core's `MishkaCmsCoreWeb.DownloadController.route/4` in `routes(:admin)`: the record
read under its resource's own policy as the signed-in user, its file from a `{module, :file}` function, opened in a hidden
frame or a `download` link.

## A day and a time

A moment is kept in UTC and told on the clock of its site, the `site.time_zone` setting. `MishkaCmsCore.Localized` and the
cells of a gervaz table do it for you on an admin page, a public page and in a task they start: write
`Localized.datetime(record.paid_at)` and shift nothing. A page's own fixed format is `Localized.gervaz_date/2`, never
`Calendar.strftime/2`, which writes UTC. A `Date` is written as it is.

`MishkaCmsCore.Runtime.TimeZones` has the rest:

- **"Today"** is `TimeZones.today()`, never `Date.utc_today()`; the day a moment falls on is `TimeZones.day(at)`.
- **A read of one day** compares with `TimeZones.starts_at(date)` and `TimeZones.starts_at(Date.add(date, 1))`. A total for each
  day groups by the quarter of an hour and is summed with `TimeZones.day_totals/1`; no SQL names a zone.
- **A job or a process of your own** has no site: `TimeZones.using(site_id, fn -> ... end)`, or `TimeZones.site(site_id)`,
  `now/1`, `today/1` and `starts_at/2` by the site's id.
- **A gervaz form and table** follow the same clock: a `:datetime` field shows and takes the site's time, says the zone under
  it and saves UTC, and a `:date_range` counts the site's days. A hook of a form (`on_validate`, `before_save`) gets UTC:
  convert nothing (`MishkaGervaz.Clock`, from gervaz 0.0.17).
- **A page that works in a site of its own choosing** says so with `TimeZones.put_site(site_id)`.
- **A field that takes a zone** is a `:select` in `:search` mode over `TimeZones.choices/0`, checked with `TimeZones.cast/1`.

A test of a time has two sites with two zones, one of them on both sides of its summer time.

## Live topics

A resource of the core broadcasts on `<record>:created | :updated | :destroyed` and on `<record>:<site_id>:…`, declared in its
`pub_sub` block. A page of an extension follows the topics one module names, never a spelled topic:
`LivePage.follow(socket, &Topics.records/1)`.

| Name | Topic |
|---|---|
| a list | `<app>:<thing>[:<site>]:created\|updated\|destroyed` |
| one record and what belongs to it | `<app>:<thing>:<id>`, `<app>:<part>:<id>` |
| a switch or a rule of the site | `<app>:<thing>:<site>:changed` |

A message for a row on screen is handed to its table (`LivePage.heard_row/4`), anything else reads
the counts once (`LivePage.soon/2`). "Pause live" is `LivePage.live_toggle/1` and `live_band/1`:
`follow/3` answers their buttons, `heard_row/4` holds what arrives meanwhile and Resume applies it
once. A countdown is `LivePage.countdown/1` (the end sent once, the core's `Countdown` hook ticks
it); Copy is `LivePage.copy/1`.

## What is off is hidden

A feature that is switched off, or that another package would bring, has no markup, no tab, no column and no dead link. One
function answers whether it is on, and every place asks it.

## A resource with many pages

When the pages of a resource make its file long, a page's additions (attributes, actions,
calculations, its gervaz table) go into its own Spark fragment in `resources/__fragments/`, one line
each in `fragments: [...]` under a comment. The only body edits are policies that must change, said in the commit.

## The shared pieces (hard rule 3)

These are what every admin page needs, here and in the extensions. They are public API: a change keeps what an extension calls, and a
new one has a `@doc`, a test and its line in `usage-rules/api.md`:

| Piece | Module |
|---|---|
| Site pick on mount, Site cell | `MishkaCmsCore.Accounts.AdminSite`, `MishkaCmsCoreWeb.Templates.SiteCell` |
| What each site has, one row a site, for a master on All sites | `MishkaCmsCoreWeb.Live.Admin.Components.SiteRows` (`read`, `own`, `among`, `reset`, `act`, `refresh/1`) |
| Live page, pause live, countdown, copy | `MishkaCmsCoreWeb.Live.Admin.LivePage` |
| Parts another extension adds | `MishkaCmsCoreWeb.Live.Admin.PageParts`, `MishkaCmsCore.Test.PagePartsCase` |
| Record page frame, tabs in the address, a record that is not here | `MishkaCmsCoreWeb.Live.Admin.RecordPage` |
| A block that reads by itself, with "Try again" | `MishkaCmsCoreWeb.Live.Admin.Panel` |
| Window, drawer, discard guard | `MishkaCmsCoreWeb.Live.Admin.Windows` (`drawer/1`, `open(socket, id, :drawer)`; `:modal` or `:drawn` for `modal/1` and `DetailModal.shell/1` with `request_close`; `before_loss/3` for a button that takes a form away) |
| A form's Cancel that asks before it drops what was typed | `MishkaCmsCoreWeb.Live.Admin.CancelAsks`, named by the resource's `form` (`events`, with the `on_cancel` hook), on a page with `Windows` and a form with `notify_dirty` |
| "Discard your changes?" on the way off a page: a link, Back, a closed tab | `MishkaCmsCoreWeb.Live.Admin.Leave` (`attach/2`, `guard/1`), after `Windows.attach`; `params:` names the query parameters that draw a form (`tab`), `changed?:` and `discarded:` are for a page that keeps what is typed itself, `open/2` is for an address an event opens, `forget/1` for a form drawn anew, `let_go/1` for a page load after a save |
| Confirm, a reason, a word to type | `MishkaCmsCoreWeb.Live.Admin.Ask` (`reason:`, whose typed words are asked about before Cancel drops them; `answer:`) |
| Address names, picked rows | `UrlNames` (`others:` names any parameter of the table's `url_sync` it has no name for), `Picked` (same folder) |
| Sidebar count | `MishkaCmsCore.Sidebar.Counts` |
| A file handed to the browser | `MishkaCmsCoreWeb.DownloadController` |
| Overview cards | `MishkaCmsCore.Dashboard.Widget` |

