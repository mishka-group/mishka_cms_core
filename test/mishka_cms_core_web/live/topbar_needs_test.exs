# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.TopbarNeedsTest do
  @moduledoc """
  The bell's "What needs you" (`MishkaCmsCore.Layouts.TopbarNeeds`): the failed jobs for whoever
  may open the activity log, under the extension whose worker runs them (the core's under "CMS"),
  each opening the log on that owner's jobs and the tab of its tone, what extensions add on
  `topbar:needs` for whoever may see it,
  listed under one folding header per group, a badge that adds their counts to the unread
  notifications, a plugin that raises leaving the
  core's item and the page, and open pages that ask again when an extension says the numbers moved.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Activity.Query
  alias MishkaCmsCore.Activity.Sources.Oban, as: ObanSource
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Layouts
  alias MishkaCmsCore.Layouts.TopbarNeeds
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCore.Test.Plugins.{TopbarNeedsBroken, TopbarNeedsProbe}
  alias MishkaInstaller.Event.{Event, EventHandler}

  defmodule ShopExtension do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "installer:extension:install"

    @impl true
    def call(payload), do: {:reply, payload}
  end

  defmodule FilesExtension do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "installer:extension:install"

    @impl true
    def call(payload), do: {:reply, payload}
  end

  @activity "/admin/dashboard/runtime/activity"
  @shop_worker "MishkaJobsShop.Order.ReminderWorker"
  @files_worker "MishkaJobsFiles.Export.Worker"

  @settings "/admin/dashboard/settings"
  @refreshed [:mishka_cms, :topbar_needs, :refreshed]

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    :persistent_term.put(:mishka_installed, true)

    on_exit(fn ->
      :persistent_term.erase(:mishka_installed)
      TopbarNeedsProbe.reset()
    end)

    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    {:ok, conn: conn, admin: admin, site: site}
  end

  describe "the core's own item" do
    test "counts the failed jobs of the viewer's site for whoever may open the activity log", %{
      admin: admin,
      site: site
    } do
      assert TopbarNeeds.collect(context(admin)) == []

      failed_job!(site.id)
      failed_job!(create_site!(name: "other", host: "other.test").id)

      assert [%{id: "jobs-cms", count: 1, tone: :error, link: link}] =
               TopbarNeeds.collect(context(admin))

      assert opens(link) ==
               {@activity,
                %{
                  "activity_filter_kind" => "job",
                  "activity_filter_owner" => "cms",
                  "activity_filter_severity" => "error"
                }}

      master = create_user_with_permissions!(["admin:dashboard:*"])
      assert [%{id: "jobs-cms", count: 2}] = TopbarNeeds.collect(context(master))

      pages_only =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)

      assert TopbarNeeds.collect(context(pages_only)) == []
    end
  end

  describe "with a plugin answering" do
    setup do
      register(TopbarNeedsProbe)
      :ok
    end

    test "lists the items the viewer may see with a count, low priority first", %{admin: admin} do
      assert [refunds, away] = TopbarNeeds.collect(context(admin))

      assert %{id: "probe-refunds", count: 3, tone: :warn, link: @settings} = refunds
      assert refunds.detail =~ "MS-4806"
      assert %{id: "probe-away", count: 1, tone: :info, link: nil, priority: 50} = away
    end

    test "puts each item under its group, one with none under the core's, the core's item too", %{
      admin: admin,
      site: site
    } do
      failed_job!(site.id)
      needs = TopbarNeeds.collect(context(admin))

      assert %{group: "Probe shop", group_id: "probe"} =
               Enum.find(needs, &(&1.id == "probe-refunds"))

      assert %{group: "CMS", group_id: "cms"} = Enum.find(needs, &(&1.id == "probe-away"))
      assert %{group: "CMS", group_id: "cms"} = Enum.find(needs, &(&1.id == "jobs-cms"))

      assert [
               %{id: "probe", label: "Probe shop", count: 3, needs: [%{id: "probe-refunds"}]},
               %{id: "cms", label: "CMS", count: 2, needs: cms}
             ] = TopbarNeeds.groups(needs)

      assert Enum.map(cms, & &1.id) == ["probe-away", "jobs-cms"]
    end

    test "the bell lists each group under a header with its total, open, folding its own list", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      failed_job!(site.id)
      view = open(conn, admin, @settings)

      assert has_element?(view, "#topbar-needs[phx-hook='RememberFolds']")

      assert has_element?(
               view,
               "#topbar-needs [aria-controls='topbar-needs-probe'][aria-expanded='true']",
               "Probe shop"
             )

      assert has_element?(view, "[aria-controls='topbar-needs-probe'] [data-group-count='3']")
      assert has_element?(view, "[aria-controls='topbar-needs-cms'] [data-group-count='2']")
      assert has_element?(view, "#topbar-needs-probe #topbar-need-probe-refunds")
      assert has_element?(view, "#topbar-needs-cms #topbar-need-probe-away")
      assert has_element?(view, "#topbar-needs-cms #topbar-need-jobs-cms")
      refute has_element?(view, "#topbar-needs-probe.hidden")
    end

    test "the bell lists them and its badge adds their counts", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      failed_job!(site.id)
      view = open(conn, admin, @settings)

      assert has_element?(view, "#topbar-bell [data-bell-count='5']")

      assert has_element?(
               view,
               "#topbar-needs #topbar-need-probe-refunds",
               "A buyer asks for a refund"
             )

      assert has_element?(view, "#topbar-need-probe-refunds[href='#{@settings}']", "3")
      assert has_element?(view, "#topbar-needs #topbar-need-jobs-cms", "1 job failed")
      refute has_element?(view, "#topbar-need-probe-gated")
      refute has_element?(view, "#topbar-need-probe-zero")

      # The row of another site's address opens nothing.
      assert has_element?(view, "div#topbar-need-probe-away")
      refute has_element?(view, "[href*='evil.com']")
    end

    test "an extension's change makes the open page ask again", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      _ref = :telemetry_test.attach_event_handlers(self(), [@refreshed])
      view = open(conn, admin, @settings)
      assert has_element?(view, "#topbar-bell [data-bell-count='4']")

      TopbarNeedsProbe.put_count(7)
      :ok = TopbarNeeds.changed(site.id)
      :ok = TopbarNeeds.changed(site.id)

      assert_receive {@refreshed, _ref, %{total: 8}, %{view: _view}}
      assert has_element?(view, "#topbar-need-probe-refunds", "7")
      assert has_element?(view, "#topbar-bell [data-bell-count='8']")

      # The two changes of one moment were collected once.
      refute_received {@refreshed, _ref, _measurements, _metadata}
    end
  end

  describe "failed jobs by who runs them" do
    setup do
      extension!(ShopExtension, :mishka_jobs_shop, "Shop", [@shop_worker])
      :ok
    end

    test "an extension's jobs are listed under its own group, the core's under CMS", %{
      admin: admin,
      site: site
    } do
      failed_job!(site.id)
      failed_job!(site.id, @shop_worker)
      failed_job!(site.id, @shop_worker)
      failed_job!(site.id, @shop_worker, "retryable")

      needs = TopbarNeeds.collect(context(admin))

      assert %{count: 1, tone: :error, group: "CMS", group_id: "cms"} =
               Enum.find(needs, &(&1.id == "jobs-cms"))

      assert %{count: 2, tone: :error, group: "Shop", group_id: "mishka_jobs_shop"} =
               failed = Enum.find(needs, &(&1.id == "jobs-mishka_jobs_shop"))

      assert %{count: 1, tone: :warn, group: "Shop", group_id: "mishka_jobs_shop"} =
               retrying = Enum.find(needs, &(&1.id == "jobs-mishka_jobs_shop-retrying"))

      assert unmarked(failed.title) =~ "2 jobs failed"
      assert unmarked(retrying.title) =~ "1 job waits for another try"

      assert {@activity, %{"activity_filter_owner" => "mishka_jobs_shop"} = failed_tab} =
               opens(failed.link)

      assert failed_tab["activity_filter_severity"] == "error"
      assert {@activity, %{"activity_filter_severity" => "warn"}} = opens(retrying.link)

      assert [%{id: "cms", count: 1}, %{id: "mishka_jobs_shop", label: "Shop", count: 3}] =
               TopbarNeeds.groups(needs)
    end

    test "a newly registered extension gets its own group with nothing else to declare", %{
      admin: admin,
      site: site
    } do
      failed_job!(site.id, @files_worker)
      assert [%{group_id: "cms"}] = TopbarNeeds.collect(context(admin))

      extension!(FilesExtension, :mishka_jobs_files, "Files", [@files_worker])

      assert [%{id: "jobs-mishka_jobs_files", group: "Files", count: 1}] =
               TopbarNeeds.collect(context(admin))
    end

    test "one query counts every owner's failed jobs", %{admin: admin, site: site} do
      extension!(FilesExtension, :mishka_jobs_files, "Files", [@files_worker])

      for worker <- ["Probe.Failed", @shop_worker, @files_worker],
          do: failed_job!(site.id, worker)

      me = self()
      handler = "jobs-by-owner-#{inspect(me)}"

      :telemetry.attach(
        handler,
        [:mishka_cms_core, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if query =~ "oban_jobs", do: send(me, :jobs_counted)
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert %{"cms" => %{discarded: 1}, "mishka_jobs_shop" => %{discarded: 1}} =
               ObanSource.failed_by_owner(admin)

      assert_received :jobs_counted
      refute_received :jobs_counted
    end

    test "a site admin counts their own site's jobs, a master every site's", %{
      admin: admin,
      site: site
    } do
      other = create_site!(name: "other", host: "other.test")
      failed_job!(site.id, @shop_worker)
      failed_job!(other.id, @shop_worker)
      failed_job!(other.id)

      assert [%{id: "jobs-mishka_jobs_shop", count: 1}] = TopbarNeeds.collect(context(admin))

      master = create_user_with_permissions!(["admin:dashboard:*"])
      needs = TopbarNeeds.collect(context(master))

      assert %{count: 2} = Enum.find(needs, &(&1.id == "jobs-mishka_jobs_shop"))
      assert %{count: 1} = Enum.find(needs, &(&1.id == "jobs-cms"))
    end

    test "the activity log the row opens lists that owner's jobs alone", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      failed_job!(site.id)
      failed_job!(site.id, @shop_worker)

      read = %{site_id: site.id, kind: "job", severity: "error"}

      assert [%{worker: @shop_worker}] = Query.page(Map.put(read, :owner, "mishka_jobs_shop"))
      assert [%{worker: "Probe.Failed"}] = Query.page(Map.put(read, :owner, "cms"))
      assert length(Query.page(Map.put(read, :owner, "nobody"))) == 2
      assert Query.total(Map.put(read, :owner, "mishka_jobs_shop")) == 1
      assert Query.page(%{site_id: site.id, kind: "content", owner: "cms"}) == []

      %{link: link} =
        admin
        |> context()
        |> TopbarNeeds.collect()
        |> Enum.find(&(&1.id == "jobs-mishka_jobs_shop"))

      html = conn |> open(admin, link) |> render()
      assert html =~ "Order: reminder"
      refute html =~ "Probe: failed"
    end
  end

  describe "a row opens the tab of its tone" do
    test "the activity log and the inbox open on the severity, any other page as it is" do
      assert opens(TopbarNeeds.tab_link(@activity, :error)) ==
               {@activity, %{"activity_filter_severity" => "error"}}

      assert opens(TopbarNeeds.tab_link(@activity <> "?activity_filter_kind=job", :warn)) ==
               {@activity,
                %{"activity_filter_kind" => "job", "activity_filter_severity" => "warn"}}

      assert opens(TopbarNeeds.tab_link("/admin/dashboard/notifications", :success)) ==
               {"/admin/dashboard/notifications", %{"notifs_filter_severity" => "success"}}

      named = @activity <> "?activity_filter_severity=info"
      assert TopbarNeeds.tab_link(named, :error) == named
      assert TopbarNeeds.tab_link(@settings, :error) == @settings
      assert TopbarNeeds.tab_link(nil, :error) == nil
    end

    test "a plugin's item to the log opens its tone's tab", %{admin: admin} do
      register(TopbarNeedsProbe)
      TopbarNeedsProbe.put_link(@activity)

      assert %{link: link} =
               admin
               |> context()
               |> TopbarNeeds.collect()
               |> Enum.find(&(&1.id == "probe-refunds"))

      assert opens(link) == {@activity, %{"activity_filter_severity" => "warn"}}
    end

    test "a notification opens its link on its severity's tab, one with none the inbox", %{
      conn: conn,
      admin: admin
    } do
      Notify.deliver({:user, admin.id}, %{type: "test:boom", title: "Boom", severity: :error})

      Notify.deliver({:user, admin.id}, %{
        type: "test:slow",
        title: "Slow",
        severity: :warn,
        link: @activity
      })

      view = open(conn, admin, @settings)

      assert has_element?(
               view,
               "[phx-value-link='/admin/dashboard/notifications?notifs_filter_severity=error']",
               "Boom"
             )

      assert has_element?(
               view,
               "[phx-value-link='#{@activity}?activity_filter_severity=warn']",
               "Slow"
             )

      assert has_element?(
               view,
               "a[href='/admin/dashboard/notifications?notifs_filter_read=false']"
             )
    end
  end

  describe "a change of one site" do
    test "concerns that site's admins and every master, a change of every site concerns all" do
      assert TopbarNeeds.concerns?(%{site_id: "a"}, "a")
      refute TopbarNeeds.concerns?(%{site_id: "a"}, "b")
      assert TopbarNeeds.concerns?(%{site_id: nil}, "b")
      assert TopbarNeeds.concerns?(%{site_id: "a"}, nil)
    end
  end

  describe "with a plugin that raises" do
    setup do
      register(TopbarNeedsBroken)
      :ok
    end

    test "the page opens and the bell keeps the core's item", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      failed_job!(site.id)

      log =
        capture_log(fn ->
          assert [%{id: "jobs-cms"}] = TopbarNeeds.collect(context(admin))

          view = open(conn, admin, @settings)
          assert has_element?(view, "#settings-form")
          assert has_element?(view, "#topbar-need-jobs-cms")
          assert has_element?(view, "#topbar-bell [data-bell-count='1']")
        end)

      assert log =~ "needs plugin is broken"
    end
  end

  describe "the bell" do
    test "adds the items' counts to the unread notifications, and lists nothing with no item" do
      need = %{
        id: "n",
        title: "Needs",
        detail: nil,
        count: 3,
        tone: :info,
        link: nil,
        priority: 1,
        group: "CMS",
        group_id: "cms"
      }

      html =
        (&Layouts.topbar/1)
        |> render_component(notification_count: 2, needs: [need])
        |> LazyHTML.from_fragment()

      assert html |> LazyHTML.query("#topbar-bell [data-bell-count]") |> LazyHTML.text() =~ "5"
      assert html |> LazyHTML.query("#topbar-needs #topbar-need-n") |> Enum.count() == 1

      # With one group its header is still drawn, so the reader sees whose items these are.
      assert html |> LazyHTML.query("[aria-controls='topbar-needs-cms']") |> LazyHTML.text() =~
               "CMS"

      empty = render_component(&Layouts.topbar/1, notification_count: 0, needs: [])
      refute empty =~ "data-bell-count"
      refute empty =~ ~s(id="topbar-needs")
    end
  end

  defp failed_job!(site_id, worker \\ "Probe.Failed", state \\ "discarded") do
    job =
      MishkaCmsCore.Repo.insert!(
        Oban.Job.new(%{"site_id" => site_id}, worker: worker, queue: "default")
      )

    MishkaCmsCore.Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
      set: [state: state, attempted_at: DateTime.utc_now(), discarded_at: DateTime.utc_now()]
    )
  end

  # An extension as the CMS sees one: an OTP app holding its worker modules, registered on
  # `installer:extension:install` under its label.
  defp extension!(plugin, app, label, workers) do
    spec = [
      description: ~c"probe",
      vsn: ~c"0.0.1",
      modules: Enum.map(workers, &Module.concat([&1])),
      registered: [],
      applications: []
    ]

    :ok = :application.load({:application, app, spec})
    on_exit(fn -> :application.unload(app) end)

    Installer.register!(plugin, Extensions.event(), %{
      extension: app,
      priority: 50,
      extra: [%{label: label, summary: "", fields: []}]
    })
  end

  defp opens(link) do
    uri = URI.parse(link)
    {uri.path, URI.decode_query(uri.query || "")}
  end

  defp register(plugin) do
    {:ok, _} =
      Event.write(%{
        name: plugin,
        event: "topbar:needs",
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile("topbar:needs", :start, false)
    on_exit(fn -> Event.unregister(:name, plugin, false) end)
  end

  defp context(user),
    do: %{current_user: user, current_site: nil, current_path: @settings, view: nil}

  defp open(conn, user, path) do
    {:ok, view, _html} =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(user.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(path)

    render_async(view)
    view
  end
end
