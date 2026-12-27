# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.NeedsSiteTest do
  @moduledoc """
  Whose site the bell's "What needs you", its number, the sidebar's status card and the sidebar's
  numbers are about: the picked site's for a master with a site picked, every site's and the
  host's own on All sites, a site admin's own site's. The same on a page that follows the pick and on
  one that does not, as it opens and after a change.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Factory, only: [create_site!: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Layouts.{SidebarStatus, TopbarNeeds}
  alias MishkaCmsCore.Repo
  alias MishkaCmsCore.Sidebar.Counts
  alias MishkaCmsCore.Test.Installer

  defmodule Viewer do
    @moduledoc "Answers one need whose title says which site's viewer it was asked for."
    use MishkaInstaller.Event.Hook, event: "topbar:needs"

    alias MishkaCmsCore.Accounts.AdminSite

    @impl true
    def call(%{needs: needs, current_user: user} = data) do
      title = "#{user.site_id || "every site"}, master: #{AdminSite.master?(user)}"
      {:reply, %{data | needs: needs ++ [%{id: "viewer", title: title, count: 1}]}}
    end
  end

  # The first follows the pick (`on_mount AdminSite`), the others do not.
  @pages [
    "/admin/dashboard/runtime/components",
    "/admin/dashboard",
    "/admin/dashboard/notifications"
  ]
  @needs_refreshed [:mishka_cms, :topbar_needs, :refreshed]
  @status_refreshed [:mishka_cms, :sidebar_status, :refreshed]

  setup :serve_localhost!

  setup %{site: site} do
    other = create_site!(name: "second-site", host: "second.test", active: true)
    cache_site(other)
    Installer.register!(Viewer, "topbar:needs")
    Installer.register!(SidebarStatus.FailedJobs, "sidebar:status")

    fail_jobs(site.id, 1)
    fail_jobs(other.id, 2)
    fail_jobs(nil, 4)
    SidebarStatus.changed(nil)

    for {id, number} <- [{site.id, 3}, {other.id, 5}] do
      Counts.put("home", number, :plain, id)
      on_exit(fn -> Counts.put("home", 0, :plain, id) end)
    end

    master = create_admin("needs-master@example.com")
    %{conn: log_in(build_conn_for_host(), master), master: master, other: other}
  end

  for page <- @pages do
    test "a master with a site picked is told of that site alone, on #{page}", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      view = open(ctx.conn, unquote(page))

      assert says(view) == %{
               jobs: 1,
               badge: 2,
               card: 1,
               menu: 3,
               viewer: "#{ctx.site.id}, master: true"
             }
    end

    test "a master on All sites is told of every site and of the host, on #{page}", ctx do
      view = open(ctx.conn, unquote(page))

      assert says(view) == %{
               jobs: 7,
               badge: 8,
               card: 7,
               menu: 8,
               viewer: "every site, master: true"
             }
    end

    test "a change is told in the picked site's numbers, on #{page}", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      view = open(ctx.conn, unquote(page))
      ref = :telemetry_test.attach_event_handlers(self(), [@needs_refreshed, @status_refreshed])

      fail_jobs(ctx.other.id, 1)
      tell_changed(ctx.other.id)
      render(view)
      fail_jobs(ctx.site.id, 1)
      tell_changed(ctx.site.id)

      assert_receive {@needs_refreshed, ^ref, %{total: 3}, _meta}
      assert_receive {@status_refreshed, ^ref, %{lines: 1}, _meta}
      assert %{jobs: 2, badge: 3, card: 2} = says(view)
    end
  end

  test "a site admin is told of their own site, whatever a master picked", ctx do
    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    admin = create_admin("needs-admin@example.com", ctx.site.id)
    conn = log_in(build_conn_for_host(), admin)

    for page <- @pages do
      assert conn |> open(page) |> says() ==
               %{jobs: 1, badge: 2, card: 1, menu: 3, viewer: "#{ctx.site.id}, master: false"}
    end
  end

  defp tell_changed(site_id) do
    TopbarNeeds.changed(site_id)
    SidebarStatus.changed(site_id)
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  # The failed jobs the bell lists, the number on it, the failed jobs the sidebar's card says, the
  # number of a menu entry and whose viewer the plugin was handed.
  defp says(view) do
    html = view |> render() |> LazyHTML.from_fragment()

    %{
      jobs: number(html, "#topbar-need-jobs-cms"),
      badge: number(html, "#topbar-bell [data-bell-count]"),
      card: number(html, "#admin-sidebar-status-card", ~r/\d+(?= failed job)/),
      menu: number(html, "#admin-sidebar-tree [data-count='home']"),
      viewer: html |> LazyHTML.query("#topbar-need-viewer") |> LazyHTML.text() |> viewer()
    }
  end

  defp viewer(text), do: ~r/\S+( site)?, master: (true|false)/ |> Regex.run(text) |> hd()

  defp number(html, selector, pattern \\ ~r/\d+/) do
    text = html |> LazyHTML.query(selector) |> LazyHTML.text() |> unmarked()
    pattern |> Regex.run(text) |> hd() |> String.to_integer()
  end

  defp fail_jobs(site_id, count) do
    now = DateTime.utc_now()

    for _job <- 1..count do
      job = Repo.insert!(Oban.Job.new(%{"site_id" => site_id}, worker: "Probe.Failed"))

      Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: "discarded", attempted_at: now, discarded_at: now]
      )
    end
  end
end
