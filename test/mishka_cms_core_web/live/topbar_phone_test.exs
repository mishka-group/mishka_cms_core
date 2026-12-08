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

  alias MishkaCmsCore.Layouts
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Test.Plugins.NestedMenu
  alias MishkaInstaller.Event.{Event, EventHandler}

  @shop NestedMenu.path()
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
      assert Sidebar.section(@shop <> "/orders-drafts") == %{eyebrow: "Orders", title: "Drafts"}
      assert Sidebar.section(@shop <> "/inbox") == %{eyebrow: "Shop", title: "Inbox"}
      assert Sidebar.section(@shop) == %{eyebrow: "Plugins", title: "Shop"}
      assert Sidebar.section(@shop <> "/order") == %{eyebrow: "Shop", title: "Orders"}

      assert Sidebar.section("/admin/dashboard/runtime/pages") ==
               %{eyebrow: "Runtime", title: "Pages"}

      assert Sidebar.section("/admin/dashboard") == %{eyebrow: nil, title: "Home"}
      assert Sidebar.section("/admin/elsewhere") == %{eyebrow: nil, title: nil}
      assert Sidebar.section(nil) == %{eyebrow: nil, title: nil}
    end
  end

  describe "the bar" do
    test "draws the menu button, the heading and the bell with its badge, 60px tall" do
      html = topbar(section: %{eyebrow: "Orders", title: "Drafts"}, notification_count: 3)

      assert classes(html, "header") =~ "#{@phone}:h-[60px]!"

      assert text(html, "#admin-phone-section [data-role=eyebrow]") == "Orders"
      assert text(html, "#admin-phone-section [data-role=title]") == "Drafts"

      # A long title wraps to a second line on a phone instead of being cut ("Refunds and di…").
      assert classes(html, "#admin-phone-section [data-role=title]") =~ "line-clamp-2"
      refute classes(html, "#admin-phone-section [data-role=title]") =~ "truncate"

      # It breaks only between words ("Customer / s" was a word split by the narrow box): a word
      # wider than the line ends in an ellipsis instead.
      title = classes(html, "#admin-phone-section [data-role=title]")
      assert title =~ "break-normal" and title =~ "hyphens-none" and title =~ "text-ellipsis"
      refute title =~ "break-words" or title =~ "hyphens-auto"
      assert classes(html, "#admin-phone-section") =~ "#{@phone}:block!"
      assert classes(html, "#admin-phone-section") =~ "hidden"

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

      assert attr(html, "#admin-menu-button", "phx-click") =~ "#admin-sidebar"
      assert classes(html, "#admin-menu-button") =~ "#{@phone}:size-11!"

      assert classes(html, "#topbar-bell") =~ "#{@phone}:size-11!"
      assert text(html, "#topbar-bell [data-bell-count]") == "3"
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

      assert classes(html, "#topbar-user-button") =~ "#{@touch}:min-h-11"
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
