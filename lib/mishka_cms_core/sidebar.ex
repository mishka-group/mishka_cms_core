# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Sidebar do
  @moduledoc """
  The admin sidebar as data — collected from plugins at runtime, filtered by what the viewer may
  see, and ordered by what the admin arranged.

  The nav used to be a hardcoded literal in `MishkaCmsCore.Layouts`: every extension's links were
  spelled out in the core, and every admin who reached the console saw all of them, including
  `/admin/dashboard/account/permissions`. This module replaces both halves. An extension declares
  its own menu and who may see it; nothing in the core names the extension.

  ## The event

  `"sidebar:menus"`, a `MishkaInstaller.Event.Hook` — the sibling of `"dashboard:widgets"`. The
  payload is `%{groups: [Group.t()], items: [Item.t()]}` and every plugin appends to either list:

      defmodule MishkaBlogWeb.SidebarMenu do
        use MishkaInstaller.Event.Hook, event: "sidebar:menus", initial: %{priority: 40}

        use Gettext, backend: MishkaCmsCore.Gettext

        @items [
          MishkaCmsCore.Sidebar.Item.new!(%{
            key: "blog",
            label: gettext_noop("Blog"),
            icon: "hero-book-open",
            path: "/admin/dashboard/blog",
            module: MishkaBlogWeb.Live.Admin.Dashboard.Home.Index,
            group: "plugins",
            order: 10,
            permissions: [
              "admin:dashboard:blog:post",
              "admin:dashboard:blog:comment"
            ],
            credit_name: "Mishka Blog",
            credit_url: "https://mishka.tools/cms/extensions/blog"
          })
        ]

        @impl true
        def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
      end

  A `label` is marked with `gettext_noop/1` and translated when the sidebar is drawn, in the language
  its admin reads the dashboard in: a descriptor is built at compile time, when nobody's language is
  known yet.

  Groups and items are two flat lists rather than a nested tree so that a group and its contents can
  come from different extensions — Blog and Documents each contribute one item to the **Plugins**
  group the core declares, without either knowing about the other.

  Unlike widgets, the payload is seeded with `core_menu/0` instead of an empty list. A widget board
  with no plugins registered is merely empty; a nav with no plugins registered is a console you
  cannot navigate — so Home, Runtime, Account and Settings are always present, whether or not
  mishka_installer has finished starting. `Enum.uniq_by/2` keeps the FIRST declaration of a key, so
  a plugin can add sections but never silently redefine a core one.

  ## Nested entries

  An item may name another item as its `parent`. The parent stays a link to its own page and opens
  the entries under it; a child may have entries of its own, two levels below the top row and no
  more. Build an extension's list with `items!/1` instead of mapping `Item.new!/1`, so a parent
  that is missing or a third level fails the build:

      @items MishkaCmsCore.Sidebar.items!([
               %{key: "shop", label: gettext_noop("Shop"), path: "/admin/dashboard/shop",
                 group: "plugins", permissions: ["admin:dashboard:shop"]},
               %{key: "shop.orders", label: gettext_noop("Orders"),
                 path: "/admin/dashboard/shop/orders", parent: "shop",
                 permissions: ["admin:dashboard:shop"]},
               %{key: "shop.returns", label: gettext_noop("Returns"),
                 path: "/admin/dashboard/shop/returns", parent: "shop.orders",
                 permissions: ["admin:dashboard:shop"]},
               %{key: "shop.order", label: gettext_noop("Order"),
                 path: "/admin/dashboard/shop/order", nav: false, mark: "shop.orders",
                 permissions: ["admin:dashboard:shop"]}
             ])

  A child is an ordinary item: it is shown only to whom its own `permissions` allow, it gets its own
  `order` and `visible` settings (its order is among its siblings), and `PageGuard` gates its
  `module`. A parent left with no child is drawn as a plain link. `mark` names the entry a
  `nav: false` page keeps marked while it is open.

  What happens to the children of a parent that is not shown depends on why it is not:

    * the viewer lacks its permissions: the children they may see move up, in its place, to the
      nearest entry that is shown, so who may open Returns and not Orders has Returns under Shop.
      Without the top row either, they stand in its section;
    * a setting hides it, or its extension is switched off on the site: they are hidden with it.

  The sidebar draws an entry with children as a link and a separate arrow that shows or hides them.
  The branch of the open page is open on load. What an admin folds or opens by hand, a group or a
  branch, is kept in the browser's `localStorage` by the `SidebarScroll` hook, because
  `Phoenix.LiveView.JS` cannot write storage; it costs no query. Under 980px the menu shows one
  level at a time, with a back row, and opens at the level of the open page.

  ## Counts

  An entry may show a number beside its label. The extension supplies it with
  `MishkaCmsCore.Sidebar.Counts.put/3`, from wherever its data changes, and open pages update the
  chip without a reload. It is kept in memory, so drawing it costs no query; zero hides it. A number
  that belongs to a site is put with that site (`Counts.put/4`) and each viewer reads their own
  site's, a master the sum.

  The number is of the whole site, so an entry whose page lists fewer rows to some of its viewers
  names who reads all of them in `count_permissions`. Everybody else sees the entry with no number
  (`counts/1`), for the number itself would tell them of rows they may not read:

      %{key: "shop.orders", permissions: ["admin:dashboard:shop"],
        count_permissions: ["admin:dashboard:shop:*"], ...}

  Left out, everybody who sees the entry reads its number. An empty list shows it to nobody. A master,
  who reads every site, always reads the number of an entry that names somebody.

  ## A bar at the bottom of a narrow screen

  The shell keeps no fixed element at the bottom of the page and leaves the safe area of a phone
  free. An extension that wants a bar of its own there draws it inside its own pages, for example
  as a `sticky bottom-0` element at the end of its content.

  ## Permissions

  `permissions` on an item is a list where holding ANY entry grants; `menu/1` compares it against
  the viewer and drops the link when nothing matches. Nothing here reads a URL: the question is
  "may this user see this link", and the answer needs the user and the item, nothing else.

  An entry names the area its data asks for, as a plain string:

    * a screen of one area — Sites, Users, Permissions, Activity, an extension's section — lists
      that area's name: `["admin:dashboard:runtime:site"]`;
    * a content list — Pages, Layouts, Components, Error Pages, Stylesheets, JS Hooks — lists its
      area and `admin:dashboard:code`, the names whose holders write its records
      (`MishkaCmsCore.Runtime.Helpers.writers/1`); Media, Translations and Redirects list their area
      alone. An admin who holds only another area, an extension's say, sees none of them and opens
      none of them;
    * an editor extension lists every name that opens its editor — the page, layout, component
      and error page areas and `admin:dashboard:code` — and the editor asks for the type it
      opens on;
    * Home, Notifications, Settings and the Plugins section list `{:under, "admin:dashboard"}`.

  An API admin holds nothing under `admin:dashboard`, so it sees no entry and opens no page.

  **This hides links; it does not guard pages.** A hidden link is still reachable by typing its URL.
  Guarding the page is the page's own job — its LiveView declares who may open it — because that is
  a server-side check on a known module rather than a string the client controls.

  ## Arrangement

  Each group and item exposes two settings, registered by `MishkaCmsCore.Sidebar.MenuSettings`:

    * `sidebar.<key>.order` — an integer; overrides the declared `order`
    * `sidebar.<key>.visible` — a boolean; `false` hides the entry from everyone

  Both are `scope: :both`, so a global default can be overridden per site: one CMS can put Blog
  above Runtime for one tenant without touching another. Values are read through
  `MishkaCmsCore.Settings.get/3` (RAM cache), and a non-integer order or non-boolean visibility is
  ignored in favour of the declaration rather than crashing the chrome.

  ## Open pages

  `changed/1` tells this node's open admin LiveViews that the entries' settings changed, and
  `MishkaCmsCore.Layouts.Nav` redraws their sidebar. `MishkaCmsCore.Runtime.States.SettingsState`
  calls it after it holds a `sidebar.*` value or an extension's `<app>.active` switch
  (`MishkaCmsCore.Install.Extensions.active?/2`), so a view that reads the menu again reads the new
  value. A site's change reaches the viewers whose menu reads that site, and the global one reaches
  every viewer.

  Event: `runtime:state:sidebar:changed` — `%{key: site_id}`, `nil` for the global value.

  Like the widget board, nothing here is cached: the hook is called at each mount so enabling or
  disabling a plugin shows up immediately. Everything else is compile-time data and ETS reads, and
  the viewer's permissions are loaded once per mount rather than once per item.

  ## What is in this file

  The whole concern, in one place: `Group` and `Item`, the two descriptors a plugin declares. They
  are small, they are useless apart, and reading the contract next to the code that applies it is
  the point.

  The order is load-bearing: both come FIRST because `@core_groups`/`@core_items` call their
  `new!/1` at compile time — a descriptor is built once when this module is compiled, not on every
  admin mount. The settings registrar stays in its own file (`MishkaCmsCore.Sidebar.MenuSettings`)
  because it is a supervised plugin, like its widget twin.
  """

  defmodule Group do
    @moduledoc """
    A collapsible section of the admin sidebar — the heading a set of `MishkaCmsCore.Sidebar.Item`
    links sit under, and the unit an admin collapses, reorders or hides.

    A group carries no path of its own: it exists only to hold items, and
    `MishkaCmsCore.Sidebar.menu/1` drops it entirely once permission filtering leaves it with none.
    `items` is filled in by `menu/1`, not by the plugin that declares the group — an extension
    contributes items with `group: "<key>"` and never has to know which other extension owns the
    section, so several extensions can share one heading (that is how Blog and Documents both land
    under **Plugins**).

    `key` is the identity: the DOM id of the collapse target, the settings key prefix
    (`sidebar.<key>.order`), and what `Sidebar.collect/0` de-duplicates on. Keep it stable — renaming
    it orphans an admin's saved order.

    `permissions` is a list where holding ANY grants — a name, or `{:under, prefix}` for anyone
    holding anything under `prefix` (`MishkaCmsCore.Accounts.Checks.AccessPermissions`); `[]` means
    "any signed-in admin". `position` is
    `:main` (the scrolling nav) or `:footer` (pinned above the sidebar's bottom edge, where Settings
    lives).

    See `MishkaCmsCore.Sidebar` for the event contract and `MishkaCmsCore.Sidebar.Item`.
    """
    use GuardedStruct

    guardedstruct do
      field(:key, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:icon, String.t(), default: "hero-squares-2x2")
      field(:order, integer(), default: 100)
      field(:permissions, list(), default: [])
      field(:position, atom(), default: :main)
      field(:items, list(), default: [])
    end

    @doc """
    Builds a group, raising on an invalid declaration.

    Menus are declared in module attributes so a descriptor is built once at compile time rather than
    on every admin mount; that also means a malformed group fails the build instead of a page render.
    """
    @spec new!(map()) :: t()
    def new!(attrs) do
      case builder(attrs) do
        {:ok, group} -> group
        error -> raise ArgumentError, "invalid sidebar group #{inspect(attrs)}: #{inspect(error)}"
      end
    end
  end

  defmodule Item do
    @moduledoc """
    One link in the admin sidebar.

    `path` is absolute (`/admin/dashboard/blog`) because that is what the browser navigates to —
    extension route tuples are scope-relative, so a menu item spells the prefix out.

    `permissions` decides who SEES this link: holding ANY entry grants — a name, or
    `{:under, prefix}` for anyone holding anything under `prefix` — and `[]` means "any signed-in
    admin". It does not decide who may open the page — the LiveView behind the link declares that
    for itself.

    `group` names the `MishkaCmsCore.Sidebar.Group` this link belongs under, or `nil` for a top-level
    link such as Home. `position` is `:main` or `:footer`.

    `module` is the LiveView this entry gates — the module Phoenix mounted, which is how
    `MishkaCmsCore.Sidebar.PageGuard` finds an entry. It is deliberately not the `path`: a path is a
    string the client spells, a module is what the router already resolved.

    `nav: false` declares a PAGE that is not a link. An extension usually shows one entry but owns
    many pages — the blog shows "Blog" and owns nine — and those pages do not share one answer to
    "who may open this": Comments is `admin:dashboard:blog:comment`, Posts is
    `admin:dashboard:blog:post`. Declaring each page
    here, hidden from the nav, is what lets them be gated apart while the sidebar still renders the
    single link it renders today.

    `phone_menu: true` on a top-row entry gives its pages the phone's section switch: below 640px
    the top bar names the entry over the page's title with a chevron, and pressing it opens the
    entry's own pages as a sheet (`MishkaCmsCore.Layouts.topbar/1`), as a section with many pages
    and a bar of its own wants. The page of one thing, a page under an entry's address that is no
    entry itself, has a back arrow to that entry there instead of the menu button. Other pages keep
    the plain heading.

    `parent` is the key of another item, and makes this one an entry under it (see "Nested entries"
    in `MishkaCmsCore.Sidebar`). A child takes its `group` and `position` from the top of its chain,
    so it sets neither. `mark` is for a `nav: false` page: the key of the entry that stays marked
    while the page is open. `children` is filled in by `MishkaCmsCore.Sidebar.menu/2`.

    See `MishkaCmsCore.Sidebar` for the event contract.
    """
    use GuardedStruct

    guardedstruct do
      field(:key, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:path, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:icon, String.t(), default: "hero-squares-2x2")

      # AN ICON OF THE EXTENSION'S OWN, the `d` of one path on a 24 by 24 board, stroked in the
      # entry's colour in place of `icon`. Left blank, `icon` is drawn.
      field(:icon_path, String.t())
      field(:group, String.t())
      field(:order, integer(), default: 100)
      field(:permissions, list(), default: [])
      field(:position, atom(), default: :main)
      field(:nav, boolean(), default: true)
      field(:module, atom())
      # WHICH EXTENSION OWNS THIS ENTRY, for the switch a site has over it — see
      # `MishkaCmsCore.Install.Extensions.active?/2`. Core's own items leave it blank and are never
      # switchable; an extension naming its OTP app here is asking to be hideable, and nothing in
      # this module ever names one back.
      field(:extension, atom())

      # WHO THE EXTENSION IS AND WHERE ITS OWN PAGE IS, for the "Powered by" line under every page it
      # owns — see `MishkaCmsCore.Sidebar.credit/1`. Both declared once, on one of the extension's
      # entries; an entry that names only one of them credits nobody.
      #
      # An extension whose own design has no such line sets `credit_footer: false` on one of its
      # entries, and none of its pages draws it — see `MishkaCmsCore.Sidebar.footer?/1`.
      field(:credit_name, String.t())
      field(:credit_url, String.t())
      field(:credit_footer, boolean(), default: true)
      field(:parent, String.t())
      field(:mark, String.t())
      # WHAT THE ENTRY'S NUMBER COUNTS ("Orders today"), the chip's title and what a screen reader
      # says with the number — see `MishkaCmsCore.Sidebar.Counts`. Left blank, the chip is the bare
      # number.
      field(:count_label, String.t())

      # WHERE THE NUMBER IS LISTED ("/events?state=not_handled"): while the entry shows a number its
      # link opens this address, so the row and the bell lead to the same list. Left blank, `path`.
      field(:count_path, String.t())

      # WHO READS THE NUMBER, as `permissions` says who sees the entry: holding any one is enough, and
      # a master, who reads every site, always does. Left blank, everybody who sees the entry; an
      # empty list, or what is no list, shows the number to nobody.
      field(:count_permissions, list())

      # A TOP-ROW ENTRY WHOSE PAGES SWITCH BY ITS OWN MENU ON A PHONE: the bar names the entry above
      # the page's title with a chevron, and pressing it opens the entry's pages as a sheet — see
      # `MishkaCmsCore.Sidebar.section/1` and `MishkaCmsCore.Layouts.topbar/1`. Ignored on a child.
      field(:phone_menu, boolean(), default: false)
      field(:children, list(), default: [])
    end

    @doc """
    Builds an item, raising on an invalid declaration.

    Menus are declared in module attributes so a descriptor is built once at compile time rather than
    on every admin mount; that also means a malformed item fails the build instead of a page render.
    """
    @spec new!(map()) :: t()
    def new!(attrs) do
      case builder(attrs) do
        {:ok, %__MODULE__{parent: parent, group: group}}
        when is_binary(parent) and is_binary(group) ->
          raise ArgumentError,
                "invalid sidebar item #{inspect(attrs)}: a child takes its group from its parent"

        {:ok, %__MODULE__{parent: key, key: key}} ->
          raise ArgumentError, "invalid sidebar item #{inspect(attrs)}: it names itself as parent"

        {:ok, item} ->
          item

        error ->
          raise ArgumentError, "invalid sidebar item #{inspect(attrs)}: #{inspect(error)}"
      end
    end
  end

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Sidebar.Counts

  use Gettext, backend: MishkaCmsCore.Gettext

  @event "sidebar:menus"
  @pubsub MishkaCmsCore.PubSub
  @max_depth 2
  @nesting_error "its parent is missing, or it sits more than two levels below its top row"

  @core_groups Enum.map(
                 [
                   %{
                     key: "runtime",
                     label: gettext_noop("Runtime"),
                     icon: "hero-folder",
                     order: 20,
                     permissions: [{:under, "admin:dashboard"}]
                   },
                   %{
                     key: "account",
                     label: gettext_noop("Account"),
                     icon: "hero-users",
                     order: 30,
                     permissions: [
                       "admin:dashboard:user",
                       "admin:dashboard:permission"
                     ]
                   },
                   %{
                     key: "plugins",
                     label: gettext_noop("Plugins"),
                     icon: "hero-squares-2x2",
                     order: 40,
                     permissions: [{:under, "admin:dashboard"}]
                   }
                 ],
                 &Group.new!/1
               )

  @core_items Enum.map(
                [
                  %{
                    key: "home",
                    label: gettext_noop("Home"),
                    icon: "hero-home",
                    path: "/admin/dashboard",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index,
                    order: 10,
                    permissions: [{:under, "admin:dashboard"}]
                  },
                  %{
                    key: "runtime.sites",
                    label: gettext_noop("Sites"),
                    icon: "hero-map-pin",
                    path: "/admin/dashboard/runtime/sites",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Site.Index,
                    group: "runtime",
                    order: 10,
                    permissions: ["admin:dashboard:runtime:site"]
                  },
                  %{
                    key: "runtime.components",
                    label: gettext_noop("Components"),
                    icon: "hero-bolt",
                    path: "/admin/dashboard/runtime/components",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Component.Index,
                    group: "runtime",
                    order: 20,
                    permissions: ["admin:dashboard:runtime:component", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.layouts",
                    label: gettext_noop("Layouts"),
                    icon: "hero-rectangle-group",
                    path: "/admin/dashboard/runtime/layouts",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Layout.Index,
                    group: "runtime",
                    order: 30,
                    permissions: ["admin:dashboard:runtime:layout", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.error_pages",
                    label: gettext_noop("Error Pages"),
                    icon: "hero-exclamation-triangle",
                    path: "/admin/dashboard/runtime/error-pages",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.ErrorPage.Index,
                    group: "runtime",
                    order: 40,
                    permissions: ["admin:dashboard:runtime:error_page", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.pages",
                    label: gettext_noop("Pages"),
                    icon: "hero-document-text",
                    path: "/admin/dashboard/runtime/pages",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Page.Index,
                    group: "runtime",
                    order: 50,
                    permissions: ["admin:dashboard:runtime:page", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.medias",
                    label: gettext_noop("Media"),
                    icon: "hero-photo",
                    path: "/admin/dashboard/runtime/medias",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Media.Index,
                    group: "runtime",
                    order: 60,
                    permissions: ["admin:dashboard:runtime:media"]
                  },
                  %{
                    key: "runtime.stylesheets",
                    label: gettext_noop("Stylesheets"),
                    icon: "hero-paint-brush",
                    path: "/admin/dashboard/runtime/stylesheets",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Stylesheet.Index,
                    group: "runtime",
                    order: 70,
                    permissions: ["admin:dashboard:runtime:stylesheet", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.js_hooks",
                    label: gettext_noop("JS Hooks"),
                    icon: "hero-code-bracket",
                    path: "/admin/dashboard/runtime/js-hooks",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.JsHook.Index,
                    group: "runtime",
                    order: 80,
                    permissions: ["admin:dashboard:runtime:js_hook", "admin:dashboard:code"]
                  },
                  %{
                    key: "runtime.translations",
                    label: gettext_noop("Translations"),
                    icon: "hero-language",
                    path: "/admin/dashboard/runtime/translations",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Translation.Index,
                    group: "runtime",
                    order: 85,
                    permissions: ["admin:dashboard:runtime:translation"]
                  },
                  %{
                    key: "runtime.redirects",
                    label: gettext_noop("Redirects"),
                    icon: "hero-link",
                    path: "/admin/dashboard/runtime/redirects",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.Redirect.Index,
                    group: "runtime",
                    order: 90,
                    permissions: ["admin:dashboard:runtime:redirect"]
                  },
                  %{
                    key: "account.users",
                    label: gettext_noop("Users"),
                    icon: "hero-user",
                    path: "/admin/dashboard/account/users",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Account.User.Index,
                    group: "account",
                    order: 10,
                    permissions: ["admin:dashboard:user"]
                  },
                  %{
                    key: "account.permissions",
                    label: gettext_noop("Permissions"),
                    icon: "hero-shield-check",
                    path: "/admin/dashboard/account/permissions",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Account.Permission.Index,
                    group: "account",
                    order: 20,
                    permissions: ["admin:dashboard:permission"]
                  },
                  # Two pages the console routes but the nav has never shown. They are declared so
                  # they have a gate of their own rather than inheriting the console-wide one; the
                  # bell in the topbar is how notifications are reached.
                  %{
                    key: "runtime.activity",
                    label: gettext_noop("Activity"),
                    icon: "hero-clock",
                    path: "/admin/dashboard/runtime/activity",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Activity.Index,
                    nav: false,
                    permissions: ["admin:dashboard:runtime:activity"]
                  },
                  %{
                    key: "notifications",
                    label: gettext_noop("Notifications"),
                    icon: "hero-bell",
                    path: "/admin/dashboard/notifications",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Notification.Index,
                    nav: false,
                    permissions: [{:under, "admin:dashboard"}]
                  },
                  %{
                    key: "settings",
                    label: gettext_noop("Settings"),
                    icon: "hero-cog-6-tooth",
                    path: "/admin/dashboard/settings",
                    module: MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.SettingsLive,
                    order: 100,
                    position: :footer,
                    # Any dashboard admin: the settings page filters its own tabs and fields per
                    # definition (`Settings.permitted?/2`), and one of those tabs is Preferences — a
                    # user's personal settings.
                    permissions: [{:under, "admin:dashboard"}]
                  }
                ],
                &Item.new!/1
              )

  @doc "The mishka_installer event extensions register their menus on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  The core's own menu — Home, the Runtime and Account sections, Plugins (the section extensions hang
  their entry point in), and Settings. This is the payload `collect/0` seeds the event with, so the
  console is navigable even with no plugin registered.
  """
  @spec core_menu() :: %{groups: [Group.t()], items: [Item.t()]}
  def core_menu, do: %{groups: @core_groups, items: @core_items}

  @doc """
  Every declared group and item — core plus every `"sidebar:menus"` plugin — with anything that is
  not a valid descriptor discarded and the first declaration of a key winning.

  Unfiltered: this is the registry, not what a given admin sees. Use `menu/1` to render.
  """
  @spec collect() :: %{groups: [Group.t()], items: [Item.t()]}
  def collect do
    case MishkaInstaller.Event.Hook.call(@event, core_menu()) do
      %{groups: groups, items: items} when is_list(groups) and is_list(items) ->
        %{groups: descriptors(groups, Group), items: items |> descriptors(Item) |> inherit()}

      _ ->
        core_menu()
    end
  end

  @doc """
  Builds an extension's items with `Item.new!/1` and checks them together, raising on a `parent`
  or `mark` that names no item of the list, and on an entry more than two levels below its top
  row. Call it in a module attribute, so a bad declaration fails the build.
  """
  @spec items!([map()]) :: [Item.t()]
  def items!(list) do
    items = Enum.map(list, &Item.new!/1)
    by_key = Map.new(items, &{&1.key, &1})

    for item <- items do
      if root(item, by_key, 0) == :error,
        do: raise(ArgumentError, "sidebar item #{inspect(item.key)}: #{@nesting_error}")

      if item.mark && !Map.has_key?(by_key, item.mark),
        do: raise(ArgumentError, "sidebar item #{inspect(item.key)} marks an unknown entry")
    end

    items
  end

  @doc """
  What `user` may see, ready to render: `%{main: [...], footer: [...], trail: [...]}`. `main` and
  `footer` are each a list of `Group.t()` (with `items` filled in) and top-level `Item.t()`
  interleaved in display order, and every item carries its own `children`. `trail` is the keys from
  the top row down to the entry of the page at `current_path`, the last one being that entry: `[]`
  when no entry declares the page. It leaves out the entries `user` may not see.

  Items the user may not see are dropped, the children they may see taking their place ("Nested
  entries" above), then groups left with no items are dropped with them — a tenant admin holding
  only `admin:dashboard:blog:post` gets Home, Plugins → Blog and Settings, and nothing else.
  Ordering and per-entry visibility come from
  Settings, resolved against the viewer's own site.
  """
  @spec menu(map() | nil, String.t() | nil) :: %{
          main: list(),
          footer: list(),
          trail: [String.t()]
        }
  def menu(user, current_path \\ nil) do
    %{groups: groups, items: items} = collect()
    user = load_permissions(user)
    site_id = site_id(user)
    on = Enum.filter(items, &(&1.nav && on?(&1, site_id)))

    {main, footer} =
      groups
      |> Enum.filter(&visible?(&1, user, site_id))
      |> Enum.concat(Enum.filter(on, &(is_nil(&1.parent) and is_nil(&1.group))))
      |> rows(on, user, site_id)
      |> Enum.split_with(&(&1.position == :main))

    %{main: main, footer: footer, trail: items |> trail(current_path) |> seen(items, user)}
  end

  defp rows(entries, items, user, site_id) do
    entries
    |> arrange(site_id)
    |> Enum.flat_map(&row(&1, items, user, site_id))
  end

  # A group with nothing in it is not drawn, and an item the viewer may not see gives its place to
  # the children they may.
  defp row(%Group{key: key} = group, items, user, site_id) do
    items
    |> Enum.filter(&(is_nil(&1.parent) and &1.group == key))
    |> rows(items, user, site_id)
    |> case do
      [] -> []
      shown -> [%{group | items: shown}]
    end
  end

  defp row(%Item{key: key} = item, items, user, site_id) do
    children =
      items
      |> Enum.filter(&(&1.parent == key))
      |> rows(items, user, site_id)

    if permitted?(item, user), do: [%{item | children: children}], else: children
  end

  defp seen(keys, items, user),
    do:
      Enum.filter(keys, fn key -> Enum.any?(items, &(&1.key == key and permitted?(&1, user))) end)

  # A child takes its group and position from the top of its chain, so the menu, the settings page
  # and the page guard all read the same item. A broken chain is dropped rather than drawn.
  defp inherit(items) do
    by_key = Map.new(items, &{&1.key, &1})

    Enum.flat_map(items, fn item ->
      case root(item, by_key, 0) do
        {:ok, top} -> [%{item | group: top.group, position: top.position}]
        :error -> []
      end
    end)
  end

  defp root(%Item{parent: nil} = item, _by_key, _depth), do: {:ok, item}
  defp root(_item, _by_key, depth) when depth >= @max_depth, do: :error

  defp root(%Item{parent: parent}, by_key, depth) do
    case by_key do
      %{^parent => up} -> root(up, by_key, depth + 1)
      _missing -> :error
    end
  end

  # The entry of the page at `path`: the declared path that matches most of it, a `nav: false` page
  # standing for the entry it marks. Then its chain of parents, top first.
  defp trail(_items, nil), do: []

  defp trail(items, path) do
    by_key = Map.new(items, &{&1.key, &1})

    items
    |> Enum.filter(&((&1.nav or is_binary(&1.mark)) and opens_path?(path, &1.path)))
    |> Enum.max_by(&String.length(&1.path), fn -> nil end)
    |> marked(by_key)
    |> chain(by_key, [])
  end

  defp marked(%Item{nav: false, mark: mark}, by_key), do: by_key[mark]
  defp marked(item, _by_key), do: item

  defp chain(nil, _by_key, keys), do: keys
  defp chain(%Item{parent: nil, key: key}, _by_key, keys), do: [key | keys]

  defp chain(%Item{parent: parent, key: key}, by_key, keys),
    do: chain(by_key[parent], by_key, [key | keys])

  defp opens_path?(current, "/admin/dashboard"), do: current == "/admin/dashboard"

  defp opens_path?(current, path),
    do: current == path or String.starts_with?(current, path <> "/")

  @doc """
  The heading of the page at `current_path`, what the top bar shows on a phone:
  `%{eyebrow: label, title: label, menu: key}`. `title` is the label of the page's entry (the one
  `menu/2` marks), and `eyebrow` the label of the entry above it or, for a top row, of its group.
  Both are the declared labels, untranslated, and `nil` where no entry names them (`eyebrow` of
  Home, both for a page the sidebar does not declare).

  `menu` is the key of the page's top-row entry when that entry sets `phone_menu: true`, and then
  `eyebrow` is that entry's label, the section the page switches in (`section_menu/2`); `nil`
  otherwise. In such a section the page of one thing (its address is not its entry's own) has
  `back`, the `%{label: label, path: path}` of the entry it belongs to; every other page has none.
  Its `here` is the key of the page's entry, the one the section's sheet marks.

      section("/admin/dashboard/runtime/pages") #=> %{eyebrow: "Runtime", title: "Pages", menu: nil}
  """
  @spec section(String.t() | nil) :: %{
          optional(:back) => %{label: String.t(), path: String.t()},
          optional(:here) => String.t(),
          eyebrow: String.t() | nil,
          title: String.t() | nil,
          menu: String.t() | nil
        }
  def section(current_path) do
    %{groups: groups, items: items} = collect()
    by_key = Map.new(items, &{&1.key, &1})

    case trail(items, current_path) do
      [] ->
        %{eyebrow: nil, title: nil, menu: nil}

      [top_key | _rest] = keys ->
        entry = by_key[List.last(keys)]
        above = keys |> Enum.drop(-1) |> List.last()
        heading(by_key[top_key], entry, above_label(by_key[above], entry, groups), current_path)
    end
  end

  defp heading(%Item{phone_menu: true} = top, %{path: path} = entry, _above, path),
    do: %{eyebrow: top.label, title: entry.label, menu: top.key, here: entry.key}

  defp heading(%Item{phone_menu: true} = top, entry, _above, _path) do
    back = %{label: entry.label, path: entry.path}
    %{eyebrow: top.label, title: entry.label, menu: top.key, here: entry.key, back: back}
  end

  defp heading(_top, entry, above, _path), do: %{eyebrow: above, title: entry.label, menu: nil}

  @doc """
  The pages of the top-row entry `key` that `user` may see, for the phone's section sheet: its
  children in the sidebar's order, each with its own `children`, as `menu/2` gives them. `[]` for
  `nil`, an entry the user does not see, or one with no child.
  """
  @spec section_menu(map() | nil, String.t() | nil) :: [Item.t()]
  def section_menu(_user, nil), do: []

  def section_menu(user, key) do
    %{main: main, footer: footer} = menu(user)

    (main ++ footer)
    |> Enum.flat_map(fn
      %Group{items: items} -> items
      %Item{} = item -> [item]
    end)
    |> Enum.find_value([], &(&1.key == key && &1.children))
  end

  defp above_label(%Item{label: label}, _entry, _groups), do: label

  defp above_label(nil, %Item{group: group}, groups),
    do: Enum.find_value(groups, &(&1.key == group && &1.label))

  @doc """
  The `order`/`visible` setting definitions for every declared entry — what
  `MishkaCmsCore.Sidebar.MenuSettings` registers with the Settings page.

  Each definition inherits the entry's own `permissions`, so an admin is never offered a switch for
  a menu they cannot see, and items are grouped under their section's heading. An entry every
  dashboard admin sees (`{:under, "admin:dashboard"}`) is arranged by the holders of
  `admin:dashboard:setting` alone, even when it also names an area.
  """
  @spec settings_definitions() :: [Settings.definition()]
  def settings_definitions do
    %{groups: groups, items: items} = collect()
    labels = Map.new(groups, &{&1.key, &1.label})

    Enum.flat_map(groups, &definitions(&1, gettext_noop("Sections"))) ++
      (items
       |> Enum.filter(& &1.nav)
       |> Enum.flat_map(&definitions(&1, Map.get(labels, &1.group, gettext_noop("Top level")))))
  end

  @doc """
  The console's Home entry — where someone refused a page is sent back to.

  Read rather than hardcoded so the landing page and its gate cannot drift from the declaration
  everything else uses.
  """
  @spec home() :: Item.t()
  def home, do: Enum.find(@core_items, &(&1.key == "home"))

  @doc """
  Where `user` should be sent when a page will not have them — Home if they may see the console, the
  site root otherwise.

  Bouncing someone to a page they would also be refused is how a redirect loop starts, so the same
  Home declaration that gates the console decides whether the console is a valid destination. Read
  through `home/0` rather than hardcoded, so the landing and its gate cannot drift.

  Used by `MishkaCmsCore.Sidebar.PageGuard` for a refusal and by the sign-out page for its "stay
  signed in" way out — both are the same question.
  """
  @spec landing_path(map() | nil) :: String.t()
  def landing_path(user) do
    home = home()

    if AccessPermissions.match?(user, %{}, permissions: home.permissions),
      do: home.path,
      else: "/"
  end

  @doc """
  The permissions declared for the LiveView `module`, or `[]` when nothing declares it.

  `[]` means "no declaration", and `MishkaCmsCore.Sidebar.PageGuard` treats that as REFUSE, not as
  "no requirement" — an admin page nobody declared is a page nobody vouched for. Forgetting a
  declaration therefore locks a page rather than opening it, and the per-extension tests fail the
  build long before anyone meets that in a browser.

  Looked up by module rather than by path on purpose: a path is a string the client spells (and can
  spell several ways), a module is what the router already resolved.
  """
  @spec permissions_for_module(module() | nil) :: [AccessPermissions.requirement()]
  def permissions_for_module(nil), do: []

  def permissions_for_module(module) do
    case Enum.find(collect().items, &(&1.module == module)) do
      %Item{permissions: permissions} -> permissions
      nil -> []
    end
  end

  @doc """
  The name and address of the extension that owns the admin page `module` mounts, for the "Powered
  by" line under it: `%{name: name, url: url}` from the `credit_name` and `credit_url` one of that
  extension's entries declares. `nil` for a core page, a page no entry declares, and an extension
  that declares both of them on no entry.
  """
  @spec credit(module() | nil) :: %{name: String.t(), url: String.t()} | nil
  def credit(nil), do: nil

  def credit(module) do
    %{items: items} = collect()

    with %Item{extension: extension} when not is_nil(extension) <-
           Enum.find(items, &(&1.module == module)),
         %Item{credit_name: name, credit_url: url} <-
           Enum.find(
             items,
             &(&1.extension == extension and is_binary(&1.credit_name) and
                 is_binary(&1.credit_url))
           ) do
      %{name: name, url: url}
    else
      _none -> nil
    end
  end

  @doc """
  Whether the page `module` mounts draws the "Powered by" line: `false` when an entry of the
  extension that owns the page declares `credit_footer: false`, `true` for every other page,
  a core page included.
  """
  @spec footer?(module() | nil) :: boolean()
  def footer?(nil), do: true

  def footer?(module) do
    %{items: items} = collect()

    case Enum.find(items, &(&1.module == module)) do
      %Item{extension: extension} when not is_nil(extension) ->
        not Enum.any?(items, &(&1.extension == extension and &1.credit_footer == false))

      _core_or_undeclared ->
        true
    end
  end

  @doc """
  Whether `user` may open the admin page at `path`, as its sidebar entry declares: `true` for a path
  no entry declares, since a link to it is not the sidebar's to judge.
  """
  @spec opens?(map() | nil, String.t()) :: boolean()
  def opens?(user, path) do
    case Enum.find(collect().items, &(&1.path == path)) do
      nil -> true
      item -> permitted?(item, user)
    end
  end

  @doc """
  The numbers of `MishkaCmsCore.Sidebar.Counts` that `user` reads, as `%{key => {number, tone}}`: those
  of their own site (a master with no site, the sum), without the number of an entry whose
  `count_permissions` they hold none of. Read from memory.
  """
  @spec counts(map() | nil) :: %{String.t() => {non_neg_integer(), Counts.tone()}}
  def counts(user) do
    counts = user |> own_site() |> Counts.for_viewer()

    collect().items
    |> Enum.filter(&is_map_key(counts, &1.key))
    |> Enum.reject(&counted?(&1, user))
    |> Enum.reduce(counts, &Map.delete(&2, &1.key))
  end

  defp own_site(%{site_id: site_id}) when is_binary(site_id), do: site_id
  defp own_site(_master), do: nil

  defp counted?(%Item{count_permissions: nil}, _user), do: true

  defp counted?(%Item{count_permissions: [_ | _] = permissions}, user),
    do: AdminSite.master?(user) or AccessPermissions.match?(user, %{}, permissions: permissions)

  defp counted?(_nobody_named, _user), do: false

  @doc """
  The permissions declared for `key`, raising when nothing declares it.

  This is the single place a page's gate is written down. A page reads its own:

      on_mount {MishkaCmsCore.LiveUserAuth,
                {:require_permission, MishkaBlogWeb.SidebarMenu.permissions("blog.posts")}}

  It raises rather than returning `[]` on a miss, and it takes a STATIC list rather than calling
  `collect/0`: both are about the same failure. A page reads this at COMPILE time, when no plugin
  has registered on the hook yet — so `collect/0` would answer `[]`, and a silent `[]` would mean
  a page that gates nothing. A typo has to break the build, not the gate.
  """
  @spec permissions([Item.t()], String.t()) :: [AccessPermissions.requirement()]
  def permissions(items, key) do
    case Enum.find(items, &(&1.key == key)) do
      %Item{permissions: permissions} ->
        permissions

      nil ->
        raise ArgumentError,
              "no sidebar item declares the key #{inspect(key)} — declared: " <>
                inspect(Enum.map(items, & &1.key))
    end
  end

  @doc "The permissions declared for one of the CORE's pages. See `permissions/2`."
  @spec permissions(String.t()) :: [AccessPermissions.requirement()]
  def permissions(key), do: permissions(@core_items, key)

  @doc """
  Tells this node's open admin LiveViews that the sidebar settings of `site_id` changed; `nil` for
  the global ones, which every viewer reads.

      Sidebar.changed(site.id)
  """
  @spec changed(String.t() | nil) :: :ok
  def changed(site_id) do
    Phoenix.PubSub.local_broadcast(@pubsub, topic(site_id), {:sidebar_changed, site_id})

    MishkaInstaller.Event.Hook.call("runtime:state:sidebar:changed", %{key: site_id},
      return: false
    )

    :ok
  end

  @doc """
  Subscribes the calling process to the changes `changed/1` announces for the menu `user` is shown:
  the global ones and those of the site the menu reads. It receives `{:sidebar_changed, site_id}`.
  """
  @spec subscribe(map() | nil) :: :ok
  def subscribe(nil), do: :ok

  def subscribe(user) do
    for topic <- Enum.uniq([topic(nil), topic(site_id(user))]),
        do: Phoenix.PubSub.subscribe(@pubsub, topic)

    :ok
  end

  defp topic(nil), do: "sidebar:all"
  defp topic(site_id), do: "sidebar:" <> site_id

  @doc "The settings key holding `key`'s position override."
  @spec order_key(String.t()) :: String.t()
  def order_key(key), do: "sidebar.#{key}.order"

  @doc "The settings key holding `key`'s on/off switch."
  @spec visible_key(String.t()) :: String.t()
  def visible_key(key), do: "sidebar.#{key}.visible"

  defp definitions(entry, group) do
    [
      Settings.define(order_key(entry.key), :integer,
        default: entry.order,
        min: 0,
        max: 1000,
        category: "sidebar",
        group: group,
        scope: :both,
        source: :plugin,
        permission: arrangers(entry.permissions),
        label: {gettext_noop("{$label} — position"), label: entry.label},
        description: gettext_noop("Lower numbers sit higher in the sidebar.")
      ),
      Settings.define(visible_key(entry.key), :boolean,
        default: true,
        category: "sidebar",
        group: group,
        scope: :both,
        source: :plugin,
        permission: arrangers(entry.permissions),
        label: {gettext_noop("{$label} — shown"), label: entry.label},
        description:
          gettext_noop(
            "Turn off to hide this entry from the sidebar for everyone who can see it."
          )
      )
    ]
  end

  # AN ENTRY EVERY DASHBOARD ADMIN SEES is the site's menu, not one area's: hiding it hides it from
  # all of them, so only the setting area arranges it, whatever area it also names.
  defp arrangers(permissions) do
    if Enum.any?(permissions, &match?({:under, _prefix}, &1)),
      do: ["admin:dashboard:setting"],
      else: permissions
  end

  defp descriptors(list, struct) do
    list
    |> Enum.filter(&is_struct(&1, struct))
    |> Enum.uniq_by(& &1.key)
  end

  defp arrange(entries, site_id), do: Enum.sort_by(entries, &{order(&1, site_id), &1.key})

  defp order(entry, site_id) do
    case Settings.get(order_key(entry.key), entry.order, site_id) do
      order when is_integer(order) -> order
      _other -> entry.order
    end
  end

  @doc """
  Whether `user` on `site_id` sees `entry` — the per-entry setting, the site's switch over the
  extension that owns it, and the permissions it declares.

  Public because it is the whole of "may this be drawn", and a caller asking about one entry should
  not have to rebuild the menu to find out.
  """
  @spec visible_to?(map(), map() | nil, String.t() | nil) :: boolean()
  def visible_to?(entry, user, site_id), do: visible?(entry, load_permissions(user), site_id)

  @doc """
  `visible_to?/3` against the site the USER is on — their own, or the master site for a master.

  This is what `menu/1` asks, so a caller checking one entry gets the same answer the menu would
  rather than the global one.
  """
  @spec visible_to?(map(), map() | nil) :: boolean()
  def visible_to?(entry, user) do
    user = load_permissions(user)
    visible?(entry, user, site_id(user))
  end

  defp visible?(entry, user, site_id), do: on?(entry, site_id) and permitted?(entry, user)

  defp on?(entry, site_id) do
    Settings.get(visible_key(entry.key), true, site_id) != false and switched_on?(entry, site_id)
  end

  # AN EXTENSION A SITE SWITCHED OFF DRAWS NOTHING. The event that collects menus knows no site —
  # it is fired once and answered by every plugin — so the question is asked here, where the site is,
  # beside the per-entry visibility it already answers. An entry naming no extension is core's, and
  # core cannot be switched off.
  defp switched_on?(%{extension: app}, site_id) when is_atom(app) and not is_nil(app),
    do: Extensions.active?(site_id, app)

  defp switched_on?(_core_entry, _site_id), do: true

  defp permitted?(%{permissions: []}, user), do: !is_nil(user)

  defp permitted?(%{permissions: required}, user),
    do: AccessPermissions.match?(user, %{}, permissions: required)

  defp site_id(%{site_id: site_id}) when is_binary(site_id), do: site_id

  # A MASTER HAS NO SITE OF THEIR OWN, AND IS STILL LOOKING AT ONE. Answering `nil` read the GLOBAL
  # settings, so a site that switched an extension off went on showing it to the master — including
  # the MASTER SITE itself, which is an ordinary site with an ordinary switch. A master who turns the
  # blog off on their own site means it, and now sees that they did.
  defp site_id(_master) do
    case SiteState.get_by_master() do
      {:ok, %{id: id}} -> id
      _no_master_site -> nil
    end
  end

  # The permission check reads `user.permissions`, and the sidebar asks it once per entry. Loading
  # them here means one query per mount instead of one per link.
  defp load_permissions(user), do: AccessPermissions.with_permissions(user)

  defmodule PageGuard do
    @moduledoc """
    `on_mount` hook that refuses an admin page to anyone whose permissions its declaration does not
    allow. Attached once, in `MishkaCmsCore.ExtensionLiveView`, so it covers every admin LiveView
    without a line in any of them.

    It reads `socket.view` — the module the router resolved — never the URL. That is the whole
    point: a URL is a string the client chooses and can spell more than one way
    (`/admin/dashboard//account/permissions` routes to the same page as the single-slash form), while
    the mounted module is a fact by the time this runs.

    `mount` is the right callback for "may this user open this page": a direct URL goes through the
    plug pipeline and mounts, and a `push_navigate` from another page skips the pipeline but still
    mounts. A `push_patch` within the same page re-runs only `handle_params`, which is fine — same
    page, same declaration, already decided here.

    **Undeclared means refused.** A page with no entry in `MishkaCmsCore.Sidebar` gets `[]` and is
    denied, so the failure mode of forgetting a declaration is a locked page, never an open one.
    """

    use Gettext, backend: MishkaCmsCore.Gettext

    import MishkaCmsCore.Helpers, only: [path: 2]

    def on_mount(:default, _params, _session, socket) do
      socket.view
      |> MishkaCmsCore.Sidebar.permissions_for_module()
      |> authorize(socket)
    end

    defp authorize(required, socket) do
      if required != [] and
           AccessPermissions.match?(socket.assigns[:current_user], %{}, permissions: required) do
        {:cont, socket}
      else
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(
           :error,
           gettext("You don't have permission to access this page")
         )
         |> Phoenix.LiveView.redirect(to: path(socket, landing(socket)))}
      end
    end

    defp landing(socket) do
      MishkaCmsCore.Sidebar.landing_path(socket.assigns[:current_user])
    end
  end
end
