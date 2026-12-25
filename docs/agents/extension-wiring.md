# Extension wiring: how an extension joins Mishka CMS

The core is not an extension, but every extension joins through contracts that live here. This page is the whole path, seen from
an extension called `my_extension`, so a change to one of these contracts is made knowing who stands on it. An extension has:

- a `_web` side with its own routes;
- admin pages under `/admin/dashboard/my_extension`;
- an entry in the admin sidebar;
- an install button for each site.

All of these are mishka_installer plugins or behaviours of the core. The host and the core never name an
extension, so removing the package removes everything it added. Paths are in the `__extensions/` folder of the CMS checkout.

What the core gives for it, and what it uses itself:

| Contract | Module |
|---|---|
| routes | `MishkaCmsCore.ExtensionRouter`; the core's own are `MishkaCmsCoreWeb.Routes` |
| menu entries and who may open a page | `MishkaCmsCore.Sidebar`, `Sidebar.Item`, `Sidebar.PageGuard`; the core's own entries are in `sidebar.ex` |
| an admin LiveView | `MishkaCmsCore.ExtensionLiveView` |
| what a site gets at install | `MishkaCmsCore.Install.Extensions`, `MishkaCmsCore.Runtime.ExtensionProvision`, `MishkaCmsCore.Runtime.ExtensionKit` |
| settings, providers | `MishkaCmsCore.Settings`, `MishkaCmsCore.ProviderRegistry` |
| what an agent may run | `MishkaCmsCore.Agent.Actions`, `MishkaCmsCore.Agent.Operation` |
| what the host starts | `MishkaCmsCore.Supervision.children/1`: `:caches`, `:engine`, `:boot` |

The host lists each web module in `config :mishka_cms_core, extensions: [...]` (the core's own `MishkaCmsCoreWeb` first) and each domain in
`config :mishka_cms, ash_domains: [...]`.

## Files to copy from

| Part | Copy from |
|---|---|
| Application and the `plugins/0` list | `mishka_document/lib/mishka_document/application.ex` and `mishka_blog/lib/mishka_blog/application.ex` (many events, grouped and commented) |
| Routes | `mishka_document/lib/mishka_document_web/routes.ex`; core's `MishkaCmsCore.ExtensionRouter` moduledoc |
| Sidebar and page permissions | `mishka_document/lib/mishka_document_web/sidebar_menu.ex`; `MishkaCmsCore.Sidebar`, `MishkaCmsCore.Sidebar.Item` |
| Install on a site | `mishka_document/lib/mishka_document/plugins/installer.ex` and `provision.ex`; `MishkaCmsCore.Runtime.ExtensionProvision`, `MishkaCmsCore.Install.Extensions` |
| An admin page | `mishka_document/lib/mishka_document_web/live/admin/dashboard/tag/` (`index.ex` + `index.html.heex`); `MishkaCmsCore.ExtensionLiveView` |
| A custom gervaz list | `mishka_blog/lib/mishka_blog_web/templates/post_card.ex`; `MishkaCmsCoreWeb.Templates.CardChrome` |
| Domain and repo | `mishka_document/lib/mishka_document.ex`, `repo.ex` |
| Dashboard cards | `mishka_blog/lib/mishka_blog/dashboard/widgets/`; `MishkaCmsCore.Dashboard.Widget` |
| The test host | `mishka_document/test/support/` (`router.ex`, `endpoint.ex`, `conn_case.ex`, `data_case.ex`, `factory.ex`) |
| A settings tab and a seed | `mishka_blog/lib/mishka_blog/plugins/blog_settings.ex`, `plugins/seed.ex` |
| Top bar, status, checks, activity | the core's moduledocs, each with an example: `MishkaCmsCore.Layouts.TopbarNeeds`, `Layouts.TopbarSearch`, `Layouts.SidebarStatus`, `Install.DoctorChecks`, `Activity.Behaviours.UnionSource` |

## The modules

The tree of an extension: the `mishka-code-design` skill, `references/structure.md`; the core's own:
[../STRUCTURE.md](../STRUCTURE.md), "This project".

A **hook** is a `use MishkaInstaller.Event.Hook` module; a **plugin**, in the admin's words, is what a
site's owner switches on and off. Every hook is listed in `Application.plugins/0`.

**An extension with many areas** gives each area one module that answers its hooks, routes, menu entries and settings, and one
Spark fragment of the domain with its resources; `Application`, `Routes` and `SidebarMenu` fold those answers together. To add
something, write it in the area's own file, and no shared file changes. The shape to copy is
`mishka_commerce/lib/mishka_commerce/area.ex` with `areas.ex`.

## The application: every hook in one list

```elixir
defmodule MyExtension.Application do
  use Application

  # Sets My Extension up on a site when an admin asks for it (`installer:extension:install`).
  @provision [MyExtension.Hooks.Installer]
  # The entry in the admin sidebar (`sidebar:menus`).
  @sidebar_menus [MyExtensionWeb.SidebarMenu]
  # One group per event, each with a comment naming it.

  @doc "Every mishka_installer plugin this extension ships; one left out never registers."
  @spec plugins() :: [module()]
  def plugins, do: @provision ++ @sidebar_menus

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(plugins(), strategy: :one_for_one, name: MyExtension.Supervisor)
  end
end
```

- A hook works only once it is in `plugins/0`.
- Group the hooks by the event they listen on, with one comment per group.
- Oban and its queues belong to the host (`AshOban.config/2` over the host's `:ash_domains`). The
  extension never starts Oban.

## Routes: `MyExtensionWeb.Routes`

```elixir
defmodule MyExtensionWeb.Routes do
  @behaviour MishkaCmsCore.ExtensionRouter

  @impl true
  def routes(:admin) do
    [
      {:live, "/my_extension", MyExtensionWeb.Live.Admin.Dashboard.Home.Index, :index},
      {:live, "/my_extension/records", MyExtensionWeb.Live.Admin.Dashboard.Record.Index, :index}
    ]
  end

  def routes(_type), do: []
end
```

- **`:admin`:** mounted under `/admin/dashboard` in the host's live session, behind sign-in.
- **`:admin_standalone`:** an admin page without the dashboard frame.
- **`:public`:** site pages. A page a visitor sees is a page of the site, not a route here.
- **`:api`:** what is not a page, such as a provider's webhook or a JSON endpoint:
  - it goes behind `ExtensionGatePlug`, so a site that switched the extension off answers 404;
  - it has no CSRF check and no session, so a `POST` route checks its own signature;
  - a path that claims an address the host owns fails to compile.

## The sidebar: `MyExtensionWeb.SidebarMenu`

```elixir
use MishkaInstaller.Event.Hook, event: "sidebar:menus", initial: %{priority: 50}

@items Enum.map(
         [
           %{extension: :my_extension, key: "my_extension", label: gettext_noop("My Extension"),
             icon: "hero-bolt", path: "/admin/dashboard/my_extension",
             module: MyExtensionWeb.Live.Admin.Dashboard.Home.Index,
             group: "plugins", order: 30, permissions: @any_area,
             credit_name: "My Extension", credit_url: "https://mishka.tools/cms"},
           %{extension: :my_extension, key: "my_extension.records", label: gettext_noop("Records"),
             path: "/admin/dashboard/my_extension/records",
             module: MyExtensionWeb.Live.Admin.Dashboard.Record.Index,
             nav: false, permissions: @record}
         ],
         &MishkaCmsCore.Sidebar.Item.new!/1
       )

def permissions(key), do: MishkaCmsCore.Sidebar.permissions(@items, key)

@impl true
def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
```

- The main entry appears under **Plugins**, and its link carries the union of the areas below it.
- A page that is not a menu link (one order, one product) is still declared, with `nav: false`, and
  lights the entry it belongs to. This is the one place its gate is written down.
- **Where an entry goes**: `parent:` is the entry it stands under, and `order:` its place among its siblings. A test that holds
  the table of the menu, with the key, the parent and the order of every entry, catches a wrong one
  (`mishka_commerce/test/mishka_commerce/areas_test.exs`).
- A page under a parent the reader may not open moves up, in the parent's place. So a page asks
  for its own permission alone, never for its parent's too.
- Each page reads its own gate from here:

  ```elixir
  on_mount {MishkaCmsCore.LiveUserAuth,
            {:require_permission, MyExtensionWeb.SidebarMenu.permissions("my_extension.records")}}
  ```

- Permission names follow `admin:dashboard:my_extension:<area>`, plus `admin:dashboard:my_extension:*`
  for the whole extension on the dashboard. For the admin JSON:API they are
  `admin:api:my_extension:<area>` and `admin:api:my_extension:*`.

## Installing on a site

- **The installer plugin.** It subscribes to `installer:extension:install` with
  `extra: [%{label:, summary:, fields: []}]`. That subscription is the whole registration: the
  install wizard and each site's install button find the extension through it.
  - It answers only `%{key: "my_extension", ask: :install, site_id:}`, and hands every other
    payload on untouched.
  - It puts its report in `:reports`. It never replies with the report, because every plugin on this
    event sees every call.
  - The actor rides on the payload, and `ExtensionProvision.missing(manifest, actor)` must be empty.
    With no actor, it answers only while the CMS itself is being installed.
- **A site is never set up behind anyone's back.** An extension is installed only when an admin asks
  for it. It never listens for a new site being created.
- **`MyExtension.Provision.manifest/0`.** It returns
  `%{app:, section:, permissions: [{name, description}], …}` plus pages, components and a snippet,
  for the extension.
- **`MyExtension.Provision.ensure!/3`.** It runs through
  `MishkaCmsCore.Runtime.ExtensionProvision`:
  - permission names first, then components, then pages;
  - it writes only what is missing and never updates a row, so a second run changes nothing;
  - it returns a report the admin reads.
- **Seeds.** `installer:seed` adds the parts an admin may ask for, such as `pages` and `samples`. Samples never ship in a
  production build.
- **Today's `rescue`.** An installer's `rescue` stays only because core offers only `ensure!`. It
  logs the error and gives the admin a fixed, translated message.

## An admin page

```elixir
defmodule MyExtensionWeb.Live.Admin.Dashboard.Record.Index do
  use MishkaCmsCore.ExtensionLiveView   # LiveView, CoreComponents, gettext, path/2, embed_templates

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: gettext("Records"), url_state: nil)}

  @impl true
  def handle_params(params, uri, socket),
    do: {:noreply, assign(socket, :url_state, MishkaGervaz.Table.Web.UrlSync.decode(params, uri, MyExtension.Record))}
end
```

- In `index.html.heex`:
  - the table is `<.live_component module={MishkaGervaz.Table.Web.Live} resource={…}
    current_user={@current_user} url_state={@url_state} />`;
  - the form is `MishkaGervaz.Form.Web.Live` inside `<.modal>`.
- Live updates:
  - a master user subscribes to `"<thing>:<event>"`;
  - a site user subscribes to `"<thing>:<site_id>:<event>"`;
  - the page subscribes only when `connected?/1`.
- Every link goes through `path(@socket, "/admin/dashboard/my_extension/…")`, and every control has a
  `data-testid`.

What a page needs beyond this: [admin-pages.md](admin-pages.md).

## Turning it on in the host (local only, never committed)

- **`config/config.exs`:**
  - `MyExtension` goes in `config :mishka_cms, ash_domains: [...]`;
  - `MyExtensionWeb` goes in `config :mishka_cms_core, extensions: [...]`, which is read for
    `<Web>.Routes`.
- **`mix.exs`:** `mishka_dep(:my_extension, "~> …")`, so the checkout under `__extensions/` is
  used when it is there.
- **In the extension's `mix.exs`:** `mishka_dep(:mishka_cms_core, …)`, `mishka_dep(:mishka_gervaz, …)`,
  `mishka_dep(:mishka_installer, …)`, with the same `mishka_dep/3` helper the other extensions use.

## CMS events an extension listens on (all in use by a shipped extension)

| Event | For |
|---|---|
| `settings:register` | the settings tab |
| `dashboard:widgets` | cards on the CMS dashboard |
| `dashboard:page_parts` | parts on an admin page |
| `topbar:needs` / `topbar:search` | what needs a person in the bell; the extension's records in the search |
| `sidebar:status` | what is wrong (a failed job, a plugin that fails) |
| `doctor:checks` | the "check and repair" window |
| `activity:sources` | important events on the Activity page |
| `agent:operations` | the writes an agent receipt can be kept for |
| `runtime:page:source` | the rows a page of the site shows ([visitor-pages.md](visitor-pages.md)) |
| `runtime:translations:used_keys` | the site's words this extension reads from code ([words.md](words.md)) |

Every event of the core, with its payload: `usage-rules/events.md`. How one is added:
[events-and-plugins.md](events-and-plugins.md).

## Rules

1. Nothing in the core or the host's code names an extension. Every link, page, setting and card is a plugin, so
   removing the package removes it all.
2. A new page means a route in `Routes`, an item in `SidebarMenu` (`nav: false` if it is not a
   link), and `on_mount` reading its gate from `SidebarMenu.permissions/1`.
3. A new hook goes into its group in `Application.plugins/0`, with a comment naming the event.
4. Install is idempotent and runs only on an admin's request.
5. The host's config lines for an extension under development stay local; only the extension's own files are committed.
6. What changes a line of the sidebar's status card calls `MishkaCmsCore.Layouts.SidebarStatus.changed/1` with the site once
   the change is committed (`Ash.Changeset.after_transaction/2`, as `sidebar/3` of
   `mishka_commerce/lib/mishka_commerce/store/store_profile.ex`). Before the commit the card reads the old row and keeps it.
7. The test host in `test/support/` mirrors the CMS router and pipelines, so tests exercise real
   tenancy and permissions.
