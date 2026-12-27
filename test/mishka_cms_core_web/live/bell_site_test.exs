# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.BellSiteTest do
  @moduledoc """
  Which notifications the top bar's bell counts and lists, the same when a page opens and after
  each live change: a master with a site picked in the top bar has that site's and those of no
  site, a master on All sites every one, a site admin their own site's. "Mark all read" and the
  inbox are about the same rows.
  """
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Factory, only: [create_site!: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest

  require Ash.Query

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification

  # The first follows the pick (`on_mount AdminSite`), the second does not.
  @pages ["/admin/dashboard/runtime/components", "/admin/dashboard"]
  @inbox "/admin/dashboard/notifications"

  setup :serve_localhost!

  setup %{site: site} do
    other = create_site!(name: "second-site", host: "second.test", active: true)
    cache_site(other)
    master = create_admin("bell-master@example.com")

    tell(master, site, "Picked site's")
    tell(master, other, "Other site's")
    tell(master, nil, "Of no site")

    %{conn: log_in(build_conn_for_host(), master), master: master, other: other}
  end

  describe "a master with a site picked" do
    setup %{master: master, site: site}, do: AdminSite.keep(master, site.id)

    for page <- @pages do
      test "has that site's and those of no site on load and live, on #{page}", ctx do
        view = open(ctx.conn, unquote(page))
        assert bell(view) == {2, ["Of no site", "Picked site's"]}

        tell(ctx.master, ctx.other, "Other site's again")
        assert live_bell(view) == {2, ["Of no site", "Picked site's"]}

        tell(ctx.master, ctx.site, "Picked site's again")
        assert live_bell(view) == {3, ["Of no site", "Picked site's", "Picked site's again"]}

        assert ctx.conn |> open(unquote(page)) |> bell() == bell(view)
      end

      test "reads one of no site from the bell, on #{page}", ctx do
        view = open(ctx.conn, unquote(page))
        id = row("Of no site").id

        view |> element("#bell-notif-#{id} button[phx-click='notify_read']") |> render_click()

        assert {1, _titles} = live_bell(view)
        assert row("Of no site").read_at
      end

      test "marks all of them read and leaves the other site's, on #{page}", ctx do
        view = open(ctx.conn, unquote(page))
        view |> element("#topbar-notifs button", "Mark all read") |> render_click()

        assert {0, _titles} = live_bell(view)
        assert row("Picked site's").read_at
        assert row("Of no site").read_at
        refute row("Other site's").read_at
      end
    end

    test "has the bell's rows in the inbox, on load and live", ctx do
      view = open(ctx.conn, @inbox)
      assert inbox(view) == ["Of no site", "Picked site's"]

      tell(ctx.master, ctx.other, "Other site's again")
      tell(ctx.master, ctx.site, "Picked site's again")

      assert {3, _titles} = live_bell(view)
      assert inbox(view) == ["Of no site", "Picked site's", "Picked site's again"]
    end

    test "keeps one row of a reminder, with its newest words", ctx do
      view = open(ctx.conn, hd(@pages))

      for title <- ["2 wait", "3 wait"] do
        tell(ctx.master, ctx.site, title, replace_key: "waiting")
        assert {3, titles} = live_bell(view)
        assert title in titles
      end

      refute has_element?(view, "#topbar-notifs", "2 wait")
    end
  end

  describe "a master on All sites" do
    for page <- @pages do
      test "has every one on load and live, on #{page}", ctx do
        view = open(ctx.conn, unquote(page))
        assert bell(view) == {3, ["Of no site", "Other site's", "Picked site's"]}

        tell(ctx.master, ctx.other, "Other site's again")
        assert {4, titles} = live_bell(view)
        assert "Other site's again" in titles

        assert ctx.conn |> open(unquote(page)) |> bell() == bell(view)
      end
    end

    test "has every one in the inbox", ctx do
      assert ctx.conn |> open(@inbox) |> inbox() ==
               ["Of no site", "Other site's", "Picked site's"]
    end
  end

  test "a site admin has their own site's on load and live", ctx do
    admin = create_admin("bell-admin@example.com", ctx.site.id)
    conn = log_in(build_conn_for_host(), admin)
    tell(admin, ctx.site, "For the admin")

    view = open(conn, hd(@pages))
    assert bell(view) == {1, ["For the admin"]}

    tell(admin, ctx.site, "For the admin again")
    assert live_bell(view) == {2, ["For the admin", "For the admin again"]}
    assert conn |> open(hd(@pages)) |> bell() == bell(view)
    assert conn |> open(@inbox) |> inbox() == ["For the admin", "For the admin again"]

    view |> element("#topbar-notifs button", "Mark all read") |> render_click()
    assert {0, _titles} = live_bell(view)
    refute row("Picked site's").read_at
  end

  defp tell(user, site, title, opts \\ []) do
    {:ok, %{delivered: 1}} =
      Notify.deliver(
        %{type: "test:x", title: title},
        [user: user.id, site_id: site && site.id] ++ opts
      )
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  # The broadcast's own message, the row the inbox hands its table, and the read each starts; a
  # change heard while the bell is read asks for one more.
  defp live_bell(view) do
    render(view)
    render(view)
    render_async(view)
    render_async(view)
    bell(view)
  end

  # The number the bell says and the titles it lists.
  defp bell(view) do
    panel = view |> element("#topbar-notifs") |> render() |> LazyHTML.from_fragment()

    unread =
      case Regex.run(~r/(\d+) unread/, panel |> LazyHTML.text() |> unmarked()) do
        [_all, count] -> String.to_integer(count)
        nil -> 0
      end

    {unread, texts(panel, "[id^='bell-notif-'] span.truncate.block:first-child")}
  end

  defp inbox(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> texts(~s([data-role="nrow"] span[class="text-[#1b1a18]"]))
  end

  defp texts(html, selector) do
    html
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    |> Enum.sort()
  end

  defp row(title) do
    Notification
    |> Ash.Query.filter(title == ^title)
    |> Ash.read_one!(authorize?: false)
  end
end
