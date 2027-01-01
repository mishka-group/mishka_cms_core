# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.TopbarPhoneTest do
  @moduledoc """
  The top bar on a phone, below 640px: 60px tall, the menu button, the heading of the open page
  taken from the sidebar's entry (`MishkaCmsCore.Sidebar.section/1`) and the bell with its badge;
  the search box, the extensions' items and the theme toggle are left out. And the menu that
  button slides in, which stays out of sight while it is closed.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaCmsCore.Layouts
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Test.Plugins.{NestedMenu, PhoneMenu}
  alias MishkaInstaller.Event.{Event, EventHandler}

  @shop NestedMenu.path()
  @desk PhoneMenu.path()
  @phone "max-[640px]"

  describe "the heading of the open page" do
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
      :ok
    end

    test "is the page's entry under the entry above it, or under its group for a top row" do
      assert Sidebar.section(@shop <> "/orders-drafts") ==
               %{eyebrow: "Orders", title: "Drafts", menu: nil}

      assert Sidebar.section(@shop <> "/inbox") == %{eyebrow: "Shop", title: "Inbox", menu: nil}
      assert Sidebar.section(@shop) == %{eyebrow: "Plugins", title: "Shop", menu: nil}
      assert Sidebar.section(@shop <> "/order") == %{eyebrow: "Shop", title: "Orders", menu: nil}

      assert Sidebar.section("/admin/dashboard/runtime/pages") ==
               %{eyebrow: "Runtime", title: "Pages", menu: nil}

      assert Sidebar.section("/admin/dashboard") == %{eyebrow: nil, title: "Home", menu: nil}
      assert Sidebar.section("/admin/elsewhere") == %{eyebrow: nil, title: nil, menu: nil}
      assert Sidebar.section(nil) == %{eyebrow: nil, title: nil, menu: nil}
    end
  end

  describe "a section with its own phone menu" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: PhoneMenu,
          event: "sidebar:menus",
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile("sidebar:menus", :start, false)
      on_exit(fn -> Event.unregister(:name, PhoneMenu, false) end)
      :ok
    end

    test "names its top entry over every page of it, at any depth" do
      assert Sidebar.section(@desk <> "/board/live") ==
               %{eyebrow: "Desk", title: "Live", menu: "desk", here: "desk.board.live"}

      assert Sidebar.section(@desk <> "/rules") == %{
               eyebrow: "Desk",
               title: "Rules",
               menu: "desk",
               here: "desk.rules"
             }
    end

    test "lists the pages of the section the reader may see, each with its own pages" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])

      assert [board, rules] = Sidebar.section_menu(user, "desk")
      assert {board.key, rules.key} == {"desk.board", "desk.rules"}
      assert Enum.map(board.children, & &1.key) == ["desk.board.live"]

      assert Sidebar.section_menu(user, nil) == []

      assert Sidebar.section_menu(create_user_with_permissions!(["admin:dashboard:blog"]), "desk") ==
               []
    end

    test "the bar's heading opens the sheet, and the search and the account leave the bar for it" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])

      html =
        topbar(
          section: Sidebar.section(@desk <> "/rules"),
          menu: Sidebar.section_menu(user, "desk"),
          current_path: @desk <> "/rules",
          counts: %{"desk.rules" => {4, :attention}}
        )

      assert attr(html, "#admin-section-switch", "phx-click") =~ "#admin-section-sheet"
      assert text(html, "#admin-section-switch [data-role=eyebrow]") == "Desk"
      assert text(html, "#admin-section-switch [data-role=title]") == "Rules"

      assert classes(html, "#topbar-user-trigger") =~ "#{@phone}:hidden!"

      # The sheet is drawn in the portals, out of the bar.
      sheet =
        html
        |> LazyHTML.query("template#admin-section-sheet-portal[data-phx-portal='#admin-portals']")
        |> LazyHTML.to_html()
        |> String.replace(~r{\A<template[^>]*>|</template>\z}, "")
        |> LazyHTML.from_fragment()

      assert sheet |> LazyHTML.query("#admin-section-sheet [data-key]") |> Enum.count() == 3
      assert classes(sheet, "[data-key='desk.rules']") =~ "bg-[#f2f1fc]"
      assert text(sheet, "[data-key='desk.rules'] [data-count]") == "4"

      assert attr(sheet, "#admin-section-sheet-search", "phx-click") =~
               "admin-topbar-search-sheet"

      assert attr(sheet, "#admin-section-sheet-account", "phx-click") =~ "#topbar-user"
    end

    test "the sheet marks the open page among the pages under an entry" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])

      sheet =
        [
          section: Sidebar.section(@desk <> "/board/live"),
          menu: Sidebar.section_menu(user, "desk"),
          current_path: @desk <> "/board/live"
        ]
        |> topbar()
        |> LazyHTML.query("template#admin-section-sheet-portal")
        |> LazyHTML.to_html()
        |> String.replace(~r{\A<template[^>]*>|</template>\z}, "")
        |> LazyHTML.from_fragment()

      assert classes(sheet, "div[data-key='desk.board']") =~ "bg-[#f2f1fc]"
      assert attr(sheet, "[data-key='desk.board.live']", "aria-current") == "page"
      assert classes(sheet, "[data-key='desk.board.live']") =~ "border-[#5b57d6]"
      assert sheet |> LazyHTML.query("[data-key='desk.rules'][aria-current]") |> Enum.empty?()
    end

    test "the sheet marks the entry the sidebar does, also for a page that is no entry" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])
      menu = Sidebar.section_menu(user, "desk")

      marked = fn path ->
        assert %{trail: trail} = Sidebar.menu(user, path)
        assert List.last(trail) == Sidebar.section(path).here

        [section: Sidebar.section(path), menu: menu, current_path: path]
        |> topbar()
        |> LazyHTML.query("template#admin-section-sheet-portal")
        |> LazyHTML.to_html()
        |> String.replace(~r{\A<template[^>]*>|</template>\z}, "")
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("div[data-key][class*='bg-[#f2f1fc]']")
        |> LazyHTML.attribute("data-key")
      end

      assert marked.(@desk) == []
      assert marked.(@desk <> "/rules") == ["desk.rules"]
      assert marked.(@desk <> "/log/7") == ["desk.rules"]
      assert marked.(@desk <> "/board/live") == ["desk.board"]
    end

    test "an entry's own icon is drawn in place of its heroicon" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])

      sheet =
        [section: Sidebar.section(@desk <> "/rules"), menu: Sidebar.section_menu(user, "desk")]
        |> topbar()
        |> LazyHTML.query("template#admin-section-sheet-portal")
        |> LazyHTML.to_html()
        |> String.replace(~r{\A<template[^>]*>|</template>\z}, "")
        |> LazyHTML.from_fragment()

      assert attr(sheet, "[data-key='desk.rules'] svg[data-icon-path] path", "d") == "M4 6h16"
      assert sheet |> LazyHTML.query("[data-key='desk.rules'] .hero-squares-2x2") |> Enum.empty?()
      refute sheet |> LazyHTML.query("[data-key='desk.board'] .hero-squares-2x2") |> Enum.empty?()
    end

    test "the page of one thing has a back arrow in the menu button's place, and no sheet to open" do
      user = create_user_with_permissions!(["admin:dashboard:probe_desk"])
      one = @desk <> "/rules/42"
      section = Sidebar.section(one)
      assert section.back == %{label: "Rules", path: @desk <> "/rules"}

      bar =
        &topbar(
          [section: section, menu: Sidebar.section_menu(user, "desk"), current_path: one] ++ &1
        )

      html = bar.(page_title: "Refunds")
      assert attr(html, "#admin-phone-back", "href") == @desk <> "/rules"
      assert html |> attr("#admin-phone-back", "aria-label") |> unmarked() == "Back to Rules"
      assert classes(html, "#admin-phone-back") =~ "#{@phone}:flex!"
      assert classes(html, "#admin-menu-button") =~ "#{@phone}:hidden!"
      assert text(html, "#admin-phone-section [data-role=eyebrow]") == "Rules"
      assert text(html, "#admin-phone-section [data-role=title]") == "Refunds"
      assert html |> LazyHTML.query("#admin-section-switch") |> Enum.empty?()
      refute html |> LazyHTML.query("#admin-section-sheet-portal") |> Enum.empty?()

      # A page that belongs somewhere else than its list says where.
      html = bar.(back: %{label: "Nightly", path: "/admin/elsewhere/7"})
      assert attr(html, "#admin-phone-back", "href") == "/admin/elsewhere/7"
      assert text(html, "#admin-phone-section [data-role=eyebrow]") == "Nightly"
      assert text(html, "#admin-phone-section [data-role=title]") == "Rules"
    end

    test "a page of the menu keeps the menu button, also when it names a way back" do
      html =
        topbar(section: Sidebar.section(@desk <> "/rules"), back: %{label: "X", path: "/x"})

      assert html |> LazyHTML.query("#admin-phone-back") |> Enum.empty?()
      refute classes(html, "#admin-menu-button") =~ "#{@phone}:hidden!"
    end

    test "a page of a section without it keeps the plain heading, the search and the account" do
      html = topbar(section: %{eyebrow: "Shop", title: "Inbox", menu: nil})

      assert html |> LazyHTML.query("#admin-section-switch") |> Enum.empty?()
      assert html |> LazyHTML.query("#admin-section-sheet-portal") |> Enum.empty?()
      refute classes(html, "#topbar-user-trigger") =~ "#{@phone}:hidden!"
    end
  end

  describe "the bar" do
    test "draws the menu button, the heading and the bell with its badge, 60px tall" do
      html = topbar(section: %{eyebrow: "Orders", title: "Drafts"}, notification_count: 3)

      assert classes(html, "header") =~ "#{@phone}:h-[60px]!"

      assert text(html, "#admin-phone-section [data-role=eyebrow]") == "Orders"
      assert text(html, "#admin-phone-section [data-role=title]") == "Drafts"
      assert classes(html, "#admin-phone-section") =~ "#{@phone}:block!"
      assert classes(html, "#admin-phone-section") =~ "hidden"

      assert attr(html, "#admin-menu-button", "phx-click") =~ "#admin-sidebar"
      assert classes(html, "#admin-menu-button") =~ "#{@phone}:size-11!"
      assert classes(html, "#topbar-bell") =~ "#{@phone}:size-11!"
      assert text(html, "#topbar-bell [data-bell-count]") == "3"
    end

    test "wraps a long title to a second line, breaking only between words" do
      html = topbar(section: %{eyebrow: "Orders", title: "Drafts"})

      # A long title wraps to a second line on a phone instead of being cut ("Refunds and di…").
      assert classes(html, "#admin-phone-section [data-role=title]") =~ "line-clamp-2"
      refute classes(html, "#admin-phone-section [data-role=title]") =~ "truncate"

      # It breaks only between words ("Customer / s" was a word split by the narrow box): a word
      # wider than the line ends in an ellipsis instead.
      title = classes(html, "#admin-phone-section [data-role=title]")
      assert title =~ "break-normal" and title =~ "hyphens-none" and title =~ "text-ellipsis"
      refute title =~ "break-words" or title =~ "hyphens-auto"
    end

    test "keeps one 56px row on a narrow phone, with 40px buttons" do
      html = topbar(section: %{eyebrow: "Orders", title: "Drafts"})
      title = classes(html, "#admin-phone-section [data-role=title]")

      # On a narrow phone the bar stays one row, 56px for a one-line title: its buttons are 40px
      # and the title 15.5px, so "Subscriptions" keeps its row; a longer title takes its second
      # line and the bar grows by it.
      refute classes(html, "header") =~ "max-[560px]:flex-wrap"
      assert classes(html, "header") =~ "max-[560px]:h-auto!"
      assert classes(html, "header") =~ "max-[560px]:min-h-14"
      refute classes(html, "#admin-phone-section") =~ "max-[560px]:contents!"
      assert title =~ "max-[560px]:text-[15.5px]"
      refute title =~ "max-[560px]:order-last"

      for selector <- ~w(#admin-menu-button #topbar-bell #admin-topbar-search-phone),
          do: assert(classes(html, selector) =~ "max-[560px]:size-10!")
    end

    test "keeps the account button a 44px tap target on a narrow phone" do
      html = topbar(section: %{eyebrow: nil, title: "Subscriptions"})
      button = classes(html, "#topbar-user-trigger")

      assert button =~ "max-[560px]:min-h-11!"
      assert button =~ "max-[560px]:min-w-11!"
      assert button =~ "justify-center"
      refute button =~ "min-h-10"
    end

    test "names the console where the sidebar names nothing" do
      html = topbar(section: nil)

      assert text(html, "#admin-phone-section [data-role=eyebrow]") == "Admin console"
      assert text(html, "#admin-phone-section [data-role=title]") == "MishkaCMS"
    end

    test "draws the search as a 44 px icon, and leaves out the box, the extensions' items and the theme toggle" do
      item = %{id: "probe", priority: 1, render: fn _assigns -> "probe" end}
      html = topbar(section: %{eyebrow: nil, title: "Home"}, items: [item])

      assert classes(html, "#admin-topbar-search-box") =~ "#{@phone}:hidden!"

      assert classes(html, "#admin-topbar-search-phone") =~ "#{@phone}:flex!"
      assert classes(html, "#admin-topbar-search-phone") =~ "size-11"
      assert classes(html, "#admin-topbar-items") =~ "#{@phone}:hidden!"

      for theme <- ~w(dark light) do
        assert classes(html, "button[data-phx-theme=#{theme}]") =~ "#{@phone}:hidden!"
      end

      refute classes(html, "#topbar-bell") =~ "#{@phone}:hidden"
    end
  end

  describe "on a touch screen" do
    @touch "pointer-coarse"

    test "every button of the bar is 44 px, and a narrow search is the phone's icon" do
      html = topbar(section: %{eyebrow: nil, title: "Subscriptions"}, notification_count: 1)

      for selector <-
            ~w(#admin-menu-button #topbar-bell button[data-phx-theme=dark] button[data-phx-theme=light]),
          do: assert(classes(html, selector) =~ "#{@touch}:size-11")

      assert classes(html, "#topbar-user-trigger") =~ "#{@touch}:min-h-11"
      assert attr(html, "button[data-phx-theme=dark]", "aria-label") == "Switch to dark"

      assert classes(html, "#admin-topbar-search") =~ "@container"
      assert classes(html, "#admin-topbar-search") =~ "#{@phone}:[container-type:normal]"
      assert classes(html, "#admin-topbar-search-box") =~ "@max-[12rem]:hidden!"
      assert classes(html, "#admin-topbar-search-phone") =~ "@max-[12rem]:flex!"
      assert classes(html, "#admin-topbar-search-form input") =~ "#{@touch}:h-11"

      # A long one-word title is never split inside the word: wider than the line, it ends in an
      # ellipsis.
      assert classes(html, "#admin-phone-section [data-role=title]") =~ "text-ellipsis"
      refute classes(html, "#admin-phone-section [data-role=title]") =~ "hyphens-auto"
    end
  end

  describe "the closed menu" do
    test "sits farther past the left edge than its shadow reaches, so no pale band shows" do
      user = create_user_with_permissions!(["admin:dashboard:*"])

      html =
        (&Layouts.sidebar/1)
        |> render_component(current_user: user, current_path: "/admin/dashboard")
        |> LazyHTML.from_fragment()

      sidebar = classes(html, "#admin-sidebar")

      [_, past_edge] =
        Regex.run(~r/max-\[980px\]:-translate-x-\[calc\(100%\+(\d+)px\)\]!/, sidebar)

      [_, blur] = Regex.run(~r/max-\[980px\]:shadow-\[0_\d+px_(\d+)px_/, sidebar)

      assert String.to_integer(past_edge) > String.to_integer(blur)
    end

    test "closes on Escape while it is open, and the focus goes back to the menu button" do
      user = create_user_with_permissions!(["admin:dashboard:*"])

      overlay =
        (&Layouts.sidebar/1)
        |> render_component(current_user: user, current_path: "/admin/dashboard")
        |> attrs("#admin-nav-overlay")

      opens = topbar(section: nil) |> attr("#admin-menu-button", "phx-click") |> JSON.decode!()

      assert ["set_attr", %{"attr" => ["data-open", "true"], "to" => "#admin-nav-overlay"}] in opens

      assert overlay["phx-key"] == "Escape"

      assert [["exec", %{"attr" => "data-close", "to" => "#admin-nav-overlay[data-open]"}]] =
               JSON.decode!(overlay["phx-window-keydown"])

      assert [["exec", %{"attr" => "data-close"}]] = JSON.decode!(overlay["phx-click"])

      closes = JSON.decode!(overlay["data-close"])
      assert ["focus", %{"to" => "#admin-menu-button"}] in closes
      assert ["remove_attr", %{"attr" => "data-open", "to" => "#admin-nav-overlay"}] in closes
      assert Enum.any?(closes, &match?(["remove_class", %{"to" => "#admin-sidebar"}], &1))
      assert Enum.any?(closes, &match?(["hide", %{"to" => "#admin-nav-overlay"}], &1))
    end
  end

  defp attrs(html, selector) do
    [attributes] =
      html |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> LazyHTML.attributes()

    Map.new(attributes)
  end

  defp topbar(assigns) do
    user = create_user_with_permissions!(["admin:dashboard:*"])

    (&Layouts.topbar/1)
    |> render_component([current_user: user] ++ assigns)
    |> LazyHTML.from_fragment()
  end

  defp attr(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name) |> hd()

  defp classes(html, selector), do: attr(html, selector, "class")

  defp text(html, selector),
    do: html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
end
