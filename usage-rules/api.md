# Shared modules, the test kit and routes

What another package may call. A module that is not here and has `@moduledoc false`, or a name that starts with `_`, is internal.

## What the host does

- Configures `:mishka_cms_core` with `repo:`, `endpoint:`, `host_app:`, `web_module:`, `core_components:` and `extensions:` (the README has an
  example), and lists the domains in `config :mishka_cms, ash_domains:`.
- Starts `MishkaCmsCore.Supervision.children/1` in three phases: `:caches` after the repo and before Oban, `:engine` after the endpoint, `:boot` last.
- Mounts the routes of every extension with `MishkaCmsCore.ExtensionRouter.extension_routes/1`.
- Runs `mix admin_css` with its assets, and `mix mishka_cms_core.gettext.collect` to gather the words it translates.
- Plugs `MishkaCmsCore.Runtime.Plugs.HealthPlug` for the health check of a deploy.

## Functions

| For | Module |
|---|---|
| read, write, declare a setting | `MishkaCmsCore.Settings`: `get/3`, `get_own/3`, `per_site/1`, `secret/2`, `put_as/4`, `define/3` |
| who a person is | `MishkaCmsCore.Accounts.Helper`: `master_user?/1`, `admin?/2`, `full_admin?/2`, `site_admin?/3` |
| hold an action to a permission | the check `MishkaCmsCore.Accounts.Checks.AccessPermissions` |
| the site a master works on | `MishkaCmsCore.Accounts.AdminSite`, as an `on_mount` |
| send an email | `MishkaCmsCore.Mail`: `email/2`, `deliver/2` |
| tell a person | `MishkaCmsCore.Notify.deliver/3` |
| remind a person in one row that stays true | `Notify.deliver/2` with `replace_key:`, then `Notify.restate/2` or `Notify.withdraw/1` when the work changes or is done |
| set up an extension on a site | `MishkaCmsCore.Runtime.ExtensionProvision`: `missing/2`, `ensure!/4`; its components: `MishkaCmsCore.Runtime.ExtensionKit` |
| words, languages, numbers and dates | `MishkaCmsCore.Gettext`, `MishkaCmsCore.Localized`, `MishkaCmsCore.Runtime.Languages`, `MishkaCmsCore.Runtime.Translations` |
| the site's clock: "today", the day of a moment, a job's site | `MishkaCmsCore.Runtime.TimeZones` |
| fetch an address somebody typed | `MishkaCmsCore.Runtime.SafeFetch`: `check/2`, `request/2`, `download/2` |
| run native code that may crash | `MishkaCmsCore.Isolated.run/4` |
| a kind of provider of your own | `MishkaCmsCore.ProviderRegistry` |
| let a person skip a failure | `MishkaCmsCore.Skip` |
| serve your actions to an agent | `MishkaCmsCore.Agent.Actions`, `MishkaCmsCore.Agent.Operation` |
| describe an editor of the visual builder | the DSL `MishkaCmsCore.Builder.Kind` |

## Pieces of an admin page

| Piece | Module |
|---|---|
| the LiveView itself | `MishkaCmsCore.ExtensionLiveView` |
| tabs, facts and buttons others may add | `MishkaCmsCoreWeb.Live.Admin.PageParts` |
| what each site has, one row a site, for a master on All sites | `MishkaCmsCoreWeb.Live.Admin.Components.SiteRows` |
| live updates, "Pause live", a countdown, copy | `MishkaCmsCoreWeb.Live.Admin.LivePage` |
| the page of one record | `MishkaCmsCoreWeb.Live.Admin.RecordPage` |
| windows and drawers that ask before they lose a form | `MishkaCmsCoreWeb.Live.Admin.Windows` |
| the same in core's `modal/1` and `DetailModal.shell/1` | `request_close={Windows.ask_close(id, :modal)}`, `Windows.open(socket, id, :modal)` |
| the same before a button replaces the form in an open window | `Windows.before_loss/3` |
| the same before a gervaz form's own Cancel drops what was typed | `events MishkaCmsCoreWeb.Live.Admin.CancelAsks` in the resource's `form`, with the hook `on_cancel fn state -> state end` |
| the same question before a link, Back or a closed tab leaves the page | `MishkaCmsCoreWeb.Live.Admin.Leave`, with `attach(params: ["tab"])` where the page's query draws the form |
| the same before an event of the page opens another address of it | `Leave.open/2` |
| a form the page draws anew counts no more; a page load after a save asks nothing | `Leave.forget/1`, `Leave.let_go/1` |
| a confirm, with a reason or a word to type | `MishkaCmsCoreWeb.Live.Admin.Ask` |
| a block that loads by itself | `MishkaCmsCoreWeb.Live.Admin.Panel` |
| picked rows, names of address keys, steps | `MishkaCmsCoreWeb.Live.Admin.Picked`, `UrlNames` and `Stepper` beside it |
| a file handed to the browser | `MishkaCmsCoreWeb.DownloadController.route/3` |
| a board of cards | `MishkaCmsCore.Dashboard.Board`, `MishkaCmsCore.Dashboard.Widget` |
| the look of gervaz tables and forms | `MishkaCmsCoreWeb.UIAdapters.Admin`, the DSL `MishkaCmsCoreWeb.TableTemplate`, `MishkaCmsCoreWeb.Templates.CardChrome` |

## The test kit

| Module | Gives |
|---|---|
| `MishkaCmsCore.Test.Boot` | `start!/1` for `test_helper.exs`: Oban's tables, the caches, the runtime, the endpoint, and a wait for the plugins |
| `MishkaCmsCore.DataCase`, `MishkaCmsCore.ConnCase` | a sandboxed connection; a `conn` and `make_api_request/3` |
| `MishkaCmsCore.Test.Factory` | `create_site!/1`, `create_user!`, `create_page!` and the like |
| `MishkaCmsCore.Test.Admin` | a signed-in admin of a master or a site |
| `MishkaCmsCore.Test.Installer` | `register!/3` a plugin for one test, `await/2`, `sweep!/1` |
| `MishkaCmsCore.Test.EventCannotRun` | an event whose plugins cannot run |
| `MishkaCmsCore.Test.PagePartsCase`, `MishkaCmsCore.Test.AgentActionsCase` | the contract of a plugin, in one `use` line |

## Routes

The admin pages are under `/admin/dashboard` (`MishkaCmsCoreWeb.Routes`). The public addresses are files and one switch: `/robots.txt`,
`/sitemap.xml`, `/favicon.ico`, the icons, `/site.webmanifest`, `/assets/css/:site/:hash`, `/assets/js/:site/:hash` and `PUT /admin/language`. An
extension may not take one of them; `MishkaCmsCore.ExtensionRouter` refuses to compile it.
