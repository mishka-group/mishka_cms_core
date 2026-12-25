# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.SidebarTest do
  @moduledoc """
  The sidebar registry: what the core declares, what a plugin may add to it, what a given admin is
  allowed to see, and how an admin's Settings rearrange it.

  `MishkaCmsCoreWeb.Test.SidebarPermissionsTest` covers the same filtering through the rendered
  chrome. Neither asserts anything about page access — the sidebar decides what is SHOWN, and the
  page behind a link decides for itself who may open it.
  """
  use MishkaCmsCore.DataCase

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.{Group, Item}
  alias MishkaCmsCore.Test.Plugins.{CreditedMenu, NestedMenu, StaffMenu}
  alias MishkaGervaz.Resource.Info.Table
  alias MishkaInstaller.Event.{Event, EventHandler}
  alias MishkaCmsCoreWeb.Live.Admin.Dashboard.{Account, Runtime}

  # Both cache writes are ETS-only, so they never touch the sandboxed connection — but ETS outlives
  # the test, so every override has to be taken back out again.
  defp override(key, value) do
    SettingsState.put(nil, key, value)
    on_exit(fn -> SettingsState.delete(nil, key) end)
  end

  defp labels(entries), do: Enum.map(entries, & &1.label)

  defp group(menu, key), do: Enum.find(menu.main, &(is_struct(&1, Group) and &1.key == key))

  describe "the core menu" do
    test "declares the console's own navigation, so a CMS with no plugin is still navigable" do
      %{groups: groups, items: items} = Sidebar.core_menu()

      assert Enum.map(groups, & &1.key) == ["runtime", "account", "plugins"]
      assert "home" in Enum.map(items, & &1.key)
      assert "settings" in Enum.map(items, & &1.key)
    end

    test "has the page every table of the runtime names as its route" do
      pages = MapSet.new(Sidebar.core_menu().items, & &1.path)

      routes =
        for resource <- Ash.Domain.Info.resources(MishkaCmsCore.Runtime),
            route = Table.route(resource),
            do: {resource, route}

      assert length(routes) > 7
      assert Enum.reject(routes, fn {_resource, route} -> route in pages end) == []
    end

    test "pins Settings to the footer and leaves everything else in the scrolling nav" do
      %{items: items} = Sidebar.core_menu()

      assert Enum.filter(items, &(&1.position == :footer)) |> labels() == ["Settings"]
    end

    test "declares an empty Plugins section — extensions fill it, the core does not name them" do
      %{items: items} = Sidebar.core_menu()

      assert Enum.filter(items, &(&1.group == "plugins")) == []
    end

    test "every core item names a permission, so no link is ungated" do
      %{items: items} = Sidebar.core_menu()

      assert Enum.all?(items, &(&1.permissions != []))
    end

    # THE CORE DECLARES ITS OWN PAGES AND NO OTHER. A page another package ships — the visual
    # editor's among them — is declared by that package's `"sidebar:menus"` plugin, so a CMS
    # without it has no such page to open.
    test "declares only the pages the core itself routes" do
      routed =
        MapSet.new(MishkaCmsCoreWeb.Routes.routes(:admin), fn {:live, _path, module, _action} ->
          module
        end)

      for item <- Sidebar.core_menu().items do
        assert MapSet.member?(routed, item.module),
               "#{item.key} declares #{inspect(item.module)}, which the core does not route"
      end
    end

    test "with no plugin answering, no page under the editor's paths is declared" do
      MishkaCmsCore.Test.EventCannotRun.stub!(Sidebar.event())

      paths = Enum.map(Sidebar.collect().items, & &1.path)

      assert paths == Enum.map(Sidebar.core_menu().items, & &1.path)
      refute Enum.any?(paths, &String.starts_with?(&1, "/admin/dashboard/runtime/builder"))
    end
  end

  describe "collect/0" do
    test "seeds the event with the core menu rather than an empty list" do
      %{groups: groups, items: items} = Sidebar.collect()

      assert Enum.map(Sidebar.core_menu().groups, & &1.key) -- Enum.map(groups, & &1.key) == []
      assert Enum.map(Sidebar.core_menu().items, & &1.key) -- Enum.map(items, & &1.key) == []
    end

    test "keeps the first declaration of a key, so a plugin cannot redefine a core entry" do
      assert %{items: items} = Sidebar.collect()
      assert Enum.uniq_by(items, & &1.key) == items
    end
  end

  describe "menu/1 — permission filtering" do
    test "a site admin sees Runtime with Sites in it, and not Account" do
      user = create_user_with_permissions!(["admin:dashboard:runtime:site"])

      menu = Sidebar.menu(user)

      assert "Sites" in labels(group(menu, "runtime").items)
      refute group(menu, "account")
    end

    test "a user admin sees Users and not Permissions, and no Runtime" do
      user = create_user_with_permissions!(["admin:dashboard:user"])

      menu = Sidebar.menu(user)

      assert labels(group(menu, "account").items) == ["Users"]
      refute group(menu, "runtime")
    end

    test "a permission admin sees Permissions and not Users" do
      user = create_user_with_permissions!(["admin:dashboard:permission"])

      assert labels(group(Sidebar.menu(user), "account").items) == ["Permissions"]
    end

    test "an admin of another area, an extension's, sees no content list" do
      for names <- [["admin:dashboard:blog:post"], ["admin:dashboard:file_seller:*"]] do
        refute group(Sidebar.menu(create_user_with_permissions!(names)), "runtime"),
               "#{inspect(names)} was shown Runtime"
      end
    end

    test "each content list is shown to its own area, and the code lists to code" do
      for {area, label} <- [
            {"component", "Components"},
            {"layout", "Layouts"},
            {"error_page", "Error Pages"},
            {"page", "Pages"},
            {"media", "Media"},
            {"stylesheet", "Stylesheets"},
            {"js_hook", "JS Hooks"},
            {"translation", "Translations"},
            {"redirect", "Redirects"}
          ] do
        user = create_user_with_permissions!(["admin:dashboard:runtime:#{area}"])

        assert labels(group(Sidebar.menu(user), "runtime").items) == [label]
      end

      coder = create_user_with_permissions!(["admin:dashboard:code"])

      assert labels(group(Sidebar.menu(coder), "runtime").items) == [
               "Components",
               "Layouts",
               "Error Pages",
               "Pages",
               "Stylesheets",
               "JS Hooks"
             ]
    end

    test "a group whose every item was filtered away is dropped with them" do
      user = create_user_with_permissions!(["admin:dashboard:blog:post"])

      menu = Sidebar.menu(user)

      refute group(menu, "account")
      refute group(menu, "runtime")
      assert labels(menu.main) == ["Home"]
      assert labels(menu.footer) == ["Settings"]
    end

    test "an API admin sees nothing: the sidebar is the dashboard's" do
      user = create_user_with_permissions!(["admin:api:*"])

      assert Sidebar.menu(user) == %{main: [], footer: [], trail: []}
    end

    test "a full dashboard admin sees everything the core declares" do
      user = create_user_with_permissions!(["admin:dashboard:*"])

      menu = Sidebar.menu(user)

      assert labels(menu.main) == ["Home", "Runtime", "Account"]
      assert "Sites" in labels(group(menu, "runtime").items)
    end

    test "the star permission sees everything the core declares" do
      user = create_user_with_permissions!(["*"])

      menu = Sidebar.menu(user)

      assert labels(menu.main) == ["Home", "Runtime", "Account"]
      assert labels(menu.footer) == ["Settings"]
    end

    test "a user holding nothing sees nothing" do
      assert Sidebar.menu(create_user!()) == %{main: [], footer: [], trail: []}
    end

    test "no user sees nothing — an absent actor is never treated as a permitted one" do
      assert Sidebar.menu(nil) == %{main: [], footer: [], trail: []}
    end

    test "works with an already-loaded actor without reloading it" do
      user = create_user_with_permissions!(["*"])

      assert Ash.Resource.loaded?(user, :permissions)
      assert labels(Sidebar.menu(user).main) == ["Home", "Runtime", "Account"]
    end

    test "works with an actor whose permissions are not loaded" do
      user = create_user_with_permissions!(["*"])
      unloaded = Ash.get!(MishkaCmsCore.Accounts.User, user.id, authorize?: false)

      refute Ash.Resource.loaded?(unloaded, :permissions)
      assert labels(Sidebar.menu(unloaded).main) == ["Home", "Runtime", "Account"]
    end
  end

  describe "menu/1 — settings" do
    setup do
      {:ok, user: create_user_with_permissions!(["*"])}
    end

    test "an order override moves an entry", %{user: user} do
      assert labels(Sidebar.menu(user).main) == ["Home", "Runtime", "Account"]

      override(Sidebar.order_key("account"), 5)

      assert labels(Sidebar.menu(user).main) == ["Account", "Home", "Runtime"]
    end

    test "an order override reorders inside a group too", %{user: user} do
      override(Sidebar.order_key("runtime.js_hooks"), 1)

      assert group(Sidebar.menu(user), "runtime").items |> labels() |> List.first() == "JS Hooks"
    end

    test "visible: false hides an entry from everyone", %{user: user} do
      override(Sidebar.visible_key("runtime.medias"), false)

      refute "Media" in labels(group(Sidebar.menu(user), "runtime").items)
    end

    # A SITE SWITCHING AN EXTENSION OFF, which is not the same question as hiding one entry: it is
    # asked of the extension and answered for every entry the extension owns at once.
    test "an extension switched off for the site draws none of its entries", %{user: user} do
      items = [
        Item.new!(%{
          key: "shop",
          label: "Shop",
          path: "/admin/dashboard/shop",
          extension: :mishka_shop
        }),
        Item.new!(%{
          key: "shop.orders",
          label: "Orders",
          path: "/admin/dashboard/shop/orders",
          extension: :mishka_shop
        })
      ]

      assert Enum.all?(items, &Sidebar.visible_to?(&1, user, nil)),
             "an extension nobody switched off is on"

      override("mishka_shop.active", false)

      refute Enum.any?(items, &Sidebar.visible_to?(&1, user, nil)),
             "the switch left one of the extension's entries behind"
    end

    # A MASTER IS LOOKING AT A SITE TOO — the master site, which is an ordinary site with an ordinary
    # switch. Reading the global settings instead went on showing an extension to the one admin who
    # had just turned it off.
    test "a master with no site of their own reads the master site's switch", %{user: user} do
      # THE ROUTING CACHE, NOT THE TABLE. `site_id/1` asks `SiteState` because every request already
      # has — it is an ETS read, and the sidebar is rebuilt on every admin mount. A row written
      # straight to the database is not in it, so a test that only creates one proves nothing about
      # what the sidebar will see.
      name = "mastersite#{System.unique_integer([:positive])}"
      master_site = create_site!(name: name, host: "#{name}.test")

      # `create_site!` has already put it in the cache as an ordinary site, and `save/1` refuses a
      # host that is there. Marking it master is a replacement, not an addition.
      SiteState.delete(master_site.id)

      :ok =
        SiteState.save(%{
          id: master_site.id,
          name: master_site.name,
          host: master_site.host,
          priority: 0,
          active: true,
          master: true
        })

      on_exit(fn -> SiteState.delete(master_site.id) end)

      item =
        Item.new!(%{
          key: "shop",
          label: "Shop",
          path: "/admin/dashboard/shop",
          extension: :mishka_shop
        })

      assert Sidebar.visible_to?(item, %{user | site_id: nil})

      # WHICHEVER MASTER THE CACHE ANSWERS WITH, and not the one this test happens to have made.
      # `SiteState.get_by_master/0` is `Enum.find` over a table the whole suite shares — 46 other
      # files write sites into it — so in a full run the first master in ETS order need not be this
      # one, and the switch went on a site the sidebar was never going to read. What is under test
      # is that a master reads the master SITE's switch, which is as true of the site the sidebar
      # actually resolves; asserting against that is the same assertion without the ordering.
      {:ok, %{id: reads_from}} = SiteState.get_by_master()

      SettingsState.put(reads_from, "mishka_shop.active", false)
      on_exit(fn -> SettingsState.delete(reads_from, "mishka_shop.active") end)

      refute Sidebar.visible_to?(item, %{user | site_id: nil}),
             "the master site's own switch did not reach the master"
    end

    # CORE CANNOT BE SWITCHED OFF. An entry naming no extension has no switch to read, and an admin
    # left without Home and Settings could not turn anything back on.
    test "an entry that names no extension is never switched off", %{user: user} do
      core = Item.new!(%{key: "home", label: "Home", path: "/admin/dashboard"})

      override("mishka_shop.active", false)

      assert Sidebar.visible_to?(core, user, nil)
    end

    test "hiding a group hides the whole section, items included", %{user: user} do
      override(Sidebar.visible_key("account"), false)

      refute group(Sidebar.menu(user), "account")
    end

    test "hiding the last item of a group drops the group with it", %{user: user} do
      for key <- ["account.users", "account.permissions"],
          do: override(Sidebar.visible_key(key), false)

      refute group(Sidebar.menu(user), "account")
    end

    test "a garbage order is ignored in favour of the declaration", %{user: user} do
      override(Sidebar.order_key("account"), "first")

      assert labels(Sidebar.menu(user).main) == ["Home", "Runtime", "Account"]
    end

    test "a garbage visibility does not hide the entry", %{user: user} do
      override(Sidebar.visible_key("account"), "no")

      assert group(Sidebar.menu(user), "account")
    end

    test "an override on one site leaves every other admin's nav alone", %{user: master} do
      site = create_site!()
      tenant = create_user_with_permissions!(["*"], site_id: site.id)
      key = Sidebar.visible_key("runtime.medias")

      SettingsState.put(site.id, key, false)
      on_exit(fn -> SettingsState.delete(site.id, key) end)

      refute "Media" in labels(group(Sidebar.menu(tenant), "runtime").items)
      assert "Media" in labels(group(Sidebar.menu(master), "runtime").items)
    end
  end

  describe "nav: false — pages that are not links" do
    test "a page declared with nav: false never renders in the sidebar" do
      user = create_user_with_permissions!(["*"])
      shown = Sidebar.menu(user).main ++ Sidebar.menu(user).footer

      paths =
        Enum.flat_map(shown, fn entry ->
          Enum.map(Map.get(entry, :items, [entry]), & &1.path)
        end)

      refute "/admin/dashboard/notifications" in paths
      refute "/admin/dashboard/runtime/activity" in paths
    end

    test "but it still declares a gate, which is the whole point" do
      assert Sidebar.permissions("runtime.activity") == ["admin:dashboard:runtime:activity"]
      assert Sidebar.permissions("notifications") == [{:under, "admin:dashboard"}]
    end

    test "and it gets no order/visible settings, since there is nothing to arrange" do
      keys = Enum.map(Sidebar.settings_definitions(), & &1.key)

      refute Sidebar.order_key("notifications") in keys
      refute Sidebar.visible_key("notifications") in keys
    end
  end

  describe "permissions/2 — the one place a page's gate is written" do
    test "returns what the matching item declares" do
      assert Sidebar.permissions("account.users") == ["admin:dashboard:user"]
    end

    test "raises on an unknown key rather than returning an ungated empty list" do
      assert_raise ArgumentError, ~r/no sidebar item declares the key/, fn ->
        Sidebar.permissions("account.userz")
      end
    end

    # Asserted by MODULE, which is what `PageGuard` actually asks. Matching on path used to be an
    # adequate proxy only because every core route was static; a parameterized one
    # (`/runtime/builder/:section/:id`) can never equal a declaration's path, and two routes may
    # legitimately share one LiveView. The module is what the router already resolved, and it is the
    # key the gate is looked up by.
    test "every routed core page has a declaration" do
      declared = MapSet.new(Sidebar.core_menu().items, & &1.module)

      for {:live, path, module, _action} <- MishkaCmsCoreWeb.Routes.routes(:admin) do
        assert MapSet.member?(declared, module),
               "#{inspect(module)} (#{path}) has no sidebar declaration, so no gate"
      end
    end

    test "the core routes no standalone page: an editor's arrive with the package that ships it" do
      assert MishkaCmsCoreWeb.Routes.routes(:admin_standalone) == []
    end

    test "every declared nav link points at a real static path" do
      for item <- Sidebar.core_menu().items, item.nav do
        assert String.starts_with?(item.path, "/admin/dashboard")

        refute String.contains?(item.path, ":"),
               "#{item.path} is a link, so it cannot take params"
      end
    end
  end

  describe "permissions_for_module/1 — what PageGuard asks" do
    test "answers with the declaration for the mounted module" do
      assert Sidebar.permissions_for_module(
               MishkaCmsCoreWeb.Live.Admin.Dashboard.Account.User.Index
             ) == ["admin:dashboard:user"]
    end

    test "an undeclared module gets [], which PageGuard reads as REFUSE" do
      assert Sidebar.permissions_for_module(SomeModule.Nobody.Declared) == []
      assert Sidebar.permissions_for_module(nil) == []
    end

    test "a page with no link of its own is still answered" do
      assert Sidebar.permissions_for_module(MishkaCmsCoreWeb.Live.Admin.Dashboard.Activity.Index) ==
               ["admin:dashboard:runtime:activity"]
    end

    test "EVERY routed admin page is declared — an omission would lock the page" do
      declared = MapSet.new(Sidebar.core_menu().items, & &1.module)

      for {:live, path, module, _action} <- MishkaCmsCoreWeb.Routes.routes(:admin) do
        assert MapSet.member?(declared, module),
               "#{path} (#{inspect(module)}) has no sidebar declaration, so PageGuard would refuse it"
      end
    end

    test "no two entries claim the same module with different permissions" do
      Sidebar.core_menu().items
      |> Enum.group_by(& &1.module, & &1.permissions)
      |> Enum.each(fn {module, lists} ->
        assert MapSet.new(lists) |> MapSet.size() == 1,
               "#{inspect(module)} is declared twice with different gates: #{inspect(lists)}"
      end)
    end

    test "the dashboard itself is reachable, so PageGuard's redirect can never loop" do
      user = create_user_with_permissions!(["admin:dashboard:blog:post"])
      required = Sidebar.permissions_for_module(MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index)

      assert MishkaCmsCore.Accounts.Checks.AccessPermissions.match?(user, %{},
               permissions: required
             )
    end
  end

  describe "credit/1 — whose name and page the line under it carries" do
    test "names no extension for a core page, an undeclared one, or none at all" do
      assert Sidebar.credit(MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index) == nil
      assert Sidebar.credit(SomeModule.Nobody.Declared) == nil
      assert Sidebar.credit(nil) == nil
    end
  end

  describe "footer?/1 — whether the page draws the Powered by line" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: CreditedMenu,
          event: "sidebar:menus",
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile("sidebar:menus", :start, false)
      on_exit(fn -> Event.unregister(:name, CreditedMenu, false) end)
    end

    test "every page of an extension that declares credit_footer: false draws none" do
      refute Sidebar.footer?(CreditedMenu.credited())
      refute Sidebar.footer?(CreditedMenu.silent())
    end

    test "a core page, an undeclared page and an extension that keeps its line draw it" do
      assert Sidebar.footer?(MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index)
      assert Sidebar.footer?(SomeModule.Nobody.Declared)
      assert Sidebar.footer?(nil)
      assert Sidebar.footer?(CreditedMenu.kept())
      assert %{name: "Kept"} = Sidebar.credit(CreditedMenu.kept())
    end

    test "the layout draws no footer when it is not shown, and the credit when it is" do
      assert render_component(&MishkaCmsCore.Layouts.footer_credit/1, shown: false) == ""
      assert render_component(&MishkaCmsCore.Layouts.footer_credit/1, shown: true) =~ "Powered by"
    end

    test "the credit names the host's version, and an extension's credit its own or none" do
      default = render_component(&MishkaCmsCore.Layouts.footer_credit/1, shown: true)
      assert default =~ "Mishka CMS"

      case MishkaCmsCore.Helpers.host_version() do
        "" -> refute default =~ ~r/>\s*v\d/
        version -> assert default =~ "v#{version}"
      end

      credit = %{name: "Kept", url: "https://example.com"}

      refute render_component(&MishkaCmsCore.Layouts.footer_credit/1, credit: credit) =~
               ~r/>\s*v\d/

      versioned = Map.put(credit, :version, "1.2.3")

      assert render_component(&MishkaCmsCore.Layouts.footer_credit/1, credit: versioned) =~
               "v1.2.3"
    end
  end

  describe "labels — marked where declared, translated where drawn" do
    test "the core declares its labels in English, the text the sidebar translates" do
      %{groups: groups, items: items} = Sidebar.core_menu()

      assert "Runtime" in labels(groups)
      assert "Sites" in labels(items)
    end

    test "a setting's label names its entry through a template the settings page translates" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      assert definitions[Sidebar.order_key("runtime.sites")].label ==
               {"{$label} — position", label: "Sites"}

      assert unmarked(Settings.text(definitions[Sidebar.order_key("runtime.sites")].label)) ==
               "Sites — position"

      MishkaCmsCore.Runtime.Languages.speak("ar")
      on_exit(fn -> MishkaCmsCore.Runtime.Languages.speak("en") end)

      assert unmarked(Settings.text(definitions[Sidebar.order_key("runtime.sites")].label)) ==
               "[ar] [ar] Sites — position"
    end
  end

  describe "the area each page asks for" do
    defp opens?(user, module) do
      AccessPermissions.match?(user, %{}, permissions: Sidebar.permissions_for_module(module))
    end

    test "a content list opens to its own area, and to no other area or API admin" do
      unrelated = create_user_with_permissions!(["admin:dashboard:file_seller:*"])
      api = create_user_with_permissions!(["admin:api:*"])

      for {area, module} <- [
            {"page", Runtime.Page.Index},
            {"media", Runtime.Media.Index},
            {"translation", Runtime.Translation.Index},
            {"redirect", Runtime.Redirect.Index}
          ] do
        holder = create_user_with_permissions!(["admin:dashboard:runtime:#{area}"])

        assert opens?(holder, module), "#{inspect(module)} refused its own area"
        refute opens?(unrelated, module), "#{inspect(module)} opened to another area"
        refute opens?(api, module), "#{inspect(module)} opened to an API admin"
      end
    end

    test "Sites, Users, Permissions and Activity open to their own area and not another's" do
      pages = create_user_with_permissions!(["admin:dashboard:runtime:page"])

      for {area, module} <- [
            {"admin:dashboard:runtime:site", Runtime.Site.Index},
            {"admin:dashboard:user", Account.User.Index},
            {"admin:dashboard:permission", Account.Permission.Index},
            {"admin:dashboard:runtime:activity",
             MishkaCmsCoreWeb.Live.Admin.Dashboard.Activity.Index}
          ] do
        holder = create_user_with_permissions!([area])

        assert opens?(holder, module), "#{inspect(module)} refused its own area"
        refute opens?(pages, module), "#{inspect(module)} opened to the page area"
      end
    end

    test "Home, Notifications and Settings open to any dashboard admin and to no API admin" do
      narrow = create_user_with_permissions!(["admin:dashboard:document:section"])
      api = create_user_with_permissions!(["admin:api:runtime:page"])

      for module <- [
            MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index,
            MishkaCmsCoreWeb.Live.Admin.Dashboard.Notification.Index,
            Runtime.SettingsLive
          ] do
        assert opens?(narrow, module), "#{inspect(module)} refused a dashboard admin"
        refute opens?(api, module), "#{inspect(module)} opened to an API admin"
      end
    end

    # THE SECTION EXTENSIONS HANG THEIR ENTRY POINTS IN: an admin of one extension area reaches its
    # link through it, so the section itself opens to anyone under `admin:dashboard`.
    test "the Plugins section opens to any dashboard admin and to no API admin" do
      plugins = Enum.find(Sidebar.core_menu().groups, &(&1.key == "plugins"))

      for names <- [
            ["admin:dashboard:blog:post"],
            ["admin:dashboard:document:section"],
            ["admin:dashboard:runtime:page"]
          ] do
        assert Sidebar.visible_to?(plugins, create_user_with_permissions!(names)),
               "Plugins was hidden from #{inspect(names)}"
      end

      for names <- [["admin:api:*"], ["admin:api:blog:post"]] do
        refute Sidebar.visible_to?(plugins, create_user_with_permissions!(names)),
               "Plugins was shown to #{inspect(names)}"
      end
    end

    test "a refused dashboard admin lands on Home, and anyone else on the site root" do
      assert Sidebar.landing_path(create_user_with_permissions!(["admin:dashboard:blog:post"])) ==
               "/admin/dashboard"

      assert Sidebar.landing_path(create_user_with_permissions!(["admin:api:*"])) == "/"
      assert Sidebar.landing_path(create_user!()) == "/"
      assert Sidebar.landing_path(nil) == "/"
    end
  end

  describe "settings_definitions/0" do
    test "registers an order and a visibility switch for every entry the nav renders" do
      keys = Enum.map(Sidebar.settings_definitions(), & &1.key)
      %{groups: groups, items: items} = Sidebar.collect()

      # `nav: false` items are pages, not links — there is no position to set and nothing to hide.
      for entry <- groups ++ Enum.filter(items, & &1.nav) do
        assert Sidebar.order_key(entry.key) in keys
        assert Sidebar.visible_key(entry.key) in keys
      end
    end

    test "every definition lands in the Sidebar tab and is site-overridable" do
      for definition <- Sidebar.settings_definitions() do
        assert definition.category == "sidebar"
        assert definition.scope == :both
        assert definition.source == :plugin
      end
    end

    test "a definition inherits its entry's permissions, so it is hidden with the menu" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      assert definitions[Sidebar.order_key("account.users")].permission == [
               "admin:dashboard:user"
             ]
    end

    test "an entry every dashboard admin sees is arranged by the settings area alone" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      assert definitions[Sidebar.order_key("home")].permission == ["admin:dashboard:setting"]
      assert definitions[Sidebar.visible_key("runtime")].permission == ["admin:dashboard:setting"]
    end

    # A CONTENT LIST IS SEEN BY ITS OWN AREA ALONE, so its switches are theirs, as Users' are the
    # user area's: an admin is never offered a switch for an entry they are not shown.
    test "each content list is arranged by its own area, and not by another" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      lists = [
        {"runtime.components", "component"},
        {"runtime.layouts", "layout"},
        {"runtime.error_pages", "error_page"},
        {"runtime.pages", "page"},
        {"runtime.medias", "media"},
        {"runtime.stylesheets", "stylesheet"},
        {"runtime.js_hooks", "js_hook"},
        {"runtime.translations", "translation"},
        {"runtime.redirects", "redirect"}
      ]

      areas = Enum.map(lists, &elem(&1, 1))

      holders =
        Map.new(areas, &{&1, create_user_with_permissions!(["admin:dashboard:runtime:#{&1}"])})

      settings = create_user_with_permissions!(["admin:dashboard:setting"])

      for {{key, area}, index} <- Enum.with_index(lists),
          other = Enum.at(areas, rem(index + 1, length(areas))),
          setting <- [Sidebar.order_key(key), Sidebar.visible_key(key)] do
        definition = Map.fetch!(definitions, setting)

        assert Settings.permitted?(definition, holders[area]), "#{setting} refused #{area}"
        refute Settings.permitted?(definition, settings), "#{setting} let the settings area in"
        refute Settings.permitted?(definition, holders[other]), "#{setting} let #{other} in"
      end
    end

    test "items are grouped under their section's heading" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      assert definitions[Sidebar.visible_key("runtime.sites")].group == "Runtime"
      assert definitions[Sidebar.visible_key("home")].group == "Top level"
      assert definitions[Sidebar.visible_key("runtime")].group == "Sections"
    end
  end

  describe "nested entries" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: NestedMenu,
          event: "sidebar:menus",
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile("sidebar:menus", :start, false)
      on_exit(fn -> Event.unregister(:name, NestedMenu, false) end)

      {:ok, user: create_user_with_permissions!(["*"])}
    end

    defp shop(menu), do: Enum.find(group(menu, "plugins").items, &(&1.key == "nested"))
    defp child(item, key), do: Enum.find(item.children, &(&1.key == key))

    test "an entry shows as one row holding its children, and three of them hold two each", %{
      user: user
    } do
      shop = shop(Sidebar.menu(user))

      assert labels(group(Sidebar.menu(user), "plugins").items) == ["Shop"]
      assert length(shop.children) == 9

      assert shop.children |> Enum.filter(&(&1.children != [])) |> labels() ==
               ["Orders", "Reports", "Stock"]

      assert labels(child(shop, "nested.orders").children) == ["Returns", "Drafts"]
    end

    test "a child takes its group and position from the top of its chain" do
      items = Map.new(Sidebar.collect().items, &{&1.key, &1})

      assert items["nested.orders"].group == "plugins"
      assert items["nested.orders.returns"].group == "plugins"
      assert items["nested.orders.returns"].position == :main
    end

    test "a child the user may not see is not shown, and the rest stay" do
      user = create_user_with_permissions!([NestedMenu.permission()])

      shop = shop(Sidebar.menu(user))

      refute "Secret" in labels(shop.children)
      assert "Orders" in labels(shop.children)
    end

    test "a parent left with no child it may show is a plain link", %{user: user} do
      for name <- ~w(overview orders inbox reports stock buyers notes taxes secret),
          do: override(Sidebar.visible_key("nested.#{name}"), false)

      assert %Item{children: [], path: path} = shop(Sidebar.menu(user))
      assert path == NestedMenu.path()
    end

    test "a child whose parent is hidden is hidden with it", %{user: user} do
      override(Sidebar.visible_key("nested.orders"), false)

      shop = shop(Sidebar.menu(user))

      refute "Orders" in labels(shop.children)
      refute Enum.any?(shop.children, &("Returns" in labels(&1.children)))
    end

    test "order and visible settings work among siblings, on both levels", %{user: user} do
      override(Sidebar.order_key("nested.taxes"), 1)
      override(Sidebar.order_key("nested.orders.drafts"), 1)
      override(Sidebar.visible_key("nested.stock.low"), false)

      shop = shop(Sidebar.menu(user))

      assert shop.children |> labels() |> List.first() == "Taxes"
      assert labels(child(shop, "nested.orders").children) == ["Drafts", "Returns"]
      assert labels(child(shop, "nested.stock").children) == ["Out"]
    end

    test "children are arranged on the settings page under their top row's section" do
      definitions = Map.new(Sidebar.settings_definitions(), &{&1.key, &1})

      assert definitions[Sidebar.order_key("nested.orders")].group == "Plugins"
      assert definitions[Sidebar.visible_key("nested.orders.returns")].group == "Plugins"
    end

    test "the trail runs from the top row down to the entry of the open page", %{user: user} do
      root = NestedMenu.path()

      assert Sidebar.menu(user, root <> "/orders-returns").trail ==
               ["nested", "nested.orders", "nested.orders.returns"]

      assert Sidebar.menu(user, root <> "/inbox/42").trail == ["nested", "nested.inbox"]
      assert Sidebar.menu(user, root).trail == ["nested"]
      assert Sidebar.menu(user).trail == []
    end

    test "a page not in the nav keeps the entry it names marked", %{user: user} do
      assert Sidebar.menu(user, NestedMenu.path() <> "/order").trail ==
               ["nested", "nested.orders"]

      assert Sidebar.menu(user, "/admin/dashboard/notifications").trail == []
    end

    test "a child is guarded by its own module and permissions, like any item" do
      assert Sidebar.permissions(Sidebar.collect().items, "nested.secret") ==
               ["admin:dashboard:probe_secret"]
    end
  end

  describe "a parent the viewer may not open" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: StaffMenu,
          event: "sidebar:menus",
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile("sidebar:menus", :start, false)
      on_exit(fn -> Event.unregister(:name, StaffMenu, false) end)
    end

    defp staff(names),
      do: names |> Enum.map(&StaffMenu.permission/1) |> create_user_with_permissions!()

    defp plugins(user), do: user |> Sidebar.menu() |> group("plugins")

    test "gives its place to the children they may open" do
      assert [%Item{key: "depot", children: children}] =
               plugins(staff(~w(desk shelf batches staff))).items

      assert labels(children) == ["Desk", "Batches", "Shelf", "Staff"]
    end

    test "holds its children as before for who may open it" do
      assert [%Item{children: children}] = plugins(staff(~w(desk goods shelf))).items
      assert labels(children) == ["Desk", "Goods"]
      assert children |> List.last() |> Map.fetch!(:children) |> labels() == ["Shelf"]
    end

    test "leaves out the children they may not open" do
      assert [%Item{children: children}] = plugins(staff(~w(shelf))).items
      assert labels(children) == ["Shelf"]
    end

    test "that is a top row leaves its children in its section" do
      assert labels(plugins(staff(~w(batches staff))).items) == ["Batches", "Staff"]
      assert Sidebar.section_menu(staff(~w(batches)), "depot") == []
    end

    test "keeps them hidden when a setting hides it, or anything above" do
      user = staff(~w(desk shelf))
      override(Sidebar.visible_key("depot.goods"), false)

      assert [%Item{children: children}] = plugins(user).items
      assert labels(children) == ["Desk"]

      override(Sidebar.visible_key("depot"), false)
      refute plugins(user)
    end

    test "is not in the trail, and the phone's sheet lists the child itself" do
      user = staff(~w(shelf))

      assert Sidebar.menu(user, StaffMenu.path("shelf")).trail == ["depot", "depot.shelf"]
      assert user |> Sidebar.section_menu("depot") |> labels() == ["Shelf"]
    end
  end

  describe "items!/1" do
    defp entry(key, extra \\ %{}),
      do: Map.merge(%{key: key, label: key, path: "/admin/dashboard/#{key}"}, extra)

    test "builds a list two levels deep" do
      assert [_, _, _] =
               Sidebar.items!([
                 entry("a"),
                 entry("b", %{parent: "a"}),
                 entry("c", %{parent: "b"})
               ])
    end

    test "refuses a third level" do
      assert_raise ArgumentError, ~r/two levels/, fn ->
        Sidebar.items!([
          entry("a"),
          entry("b", %{parent: "a"}),
          entry("c", %{parent: "b"}),
          entry("d", %{parent: "c"})
        ])
      end
    end

    test "refuses a parent that is not in the list" do
      assert_raise ArgumentError, ~r/parent is missing/, fn ->
        Sidebar.items!([entry("b", %{parent: "a"})])
      end
    end

    test "refuses a mark that names no entry of the list" do
      assert_raise ArgumentError, ~r/marks an unknown entry/, fn ->
        Sidebar.items!([entry("a", %{nav: false, mark: "z"})])
      end
    end

    test "refuses a child that sets its own group, or names itself" do
      assert_raise ArgumentError, ~r/group from its parent/, fn ->
        Item.new!(entry("b", %{parent: "a", group: "plugins"}))
      end

      assert_raise ArgumentError, ~r/names itself/, fn ->
        Item.new!(entry("a", %{parent: "a"}))
      end
    end
  end

  describe "descriptors" do
    test "an item refuses to build without the fields the sidebar renders from" do
      assert_raise ArgumentError, fn -> Item.new!(%{key: "x", label: "X"}) end
      assert_raise ArgumentError, fn -> Group.new!(%{key: "x"}) end
    end

    test "an item defaults to the main nav, no group, and no extra gate" do
      item = Item.new!(%{key: "x", label: "X", path: "/admin/dashboard/x"})

      assert item.position == :main
      assert item.group == nil
      assert item.permissions == []
    end
  end
end
