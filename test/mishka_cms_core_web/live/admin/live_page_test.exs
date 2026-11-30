# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.LivePageHostLive do
  @moduledoc false
  use Phoenix.LiveView

  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @impl true
  def mount(_params, session, socket) do
    new_socket =
      socket
      |> assign(:current_user, session["current_user"])
      |> assign(:all_sites, session["all_sites"] == true)
      |> assign(:reads, 0)
      |> LivePage.follow(&["rows:#{&1}"])

    {:ok, new_socket}
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    tables = %{Page => "pages-table"}
    {:noreply, LivePage.heard_row(socket, message, tables, &read_again/1)}
  end

  defp read_again(socket), do: Phoenix.Component.update(socket, :reads, &(&1 + 1))

  @impl true
  def render(assigns), do: ~H"<p id=\"reads\">{@reads}</p>"
end

defmodule MishkaCmsCoreWeb.Live.Admin.LivePageTest do
  @moduledoc """
  An extension's admin page stays live through `MishkaCmsCoreWeb.Live.Admin.LivePage`: it hears the
  topics of the site it shows (every active site on All sites), hands a changed row to the table
  that lists it, and reads its counts once for a burst of changes.
  """
  use MishkaCmsCore.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Factory
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias MishkaCmsCoreWeb.Live.Admin.LivePageHostLive

  setup do
    SiteState.clear()
    site_a = cached_site!(name: "site-a", host: "a.test")
    site_b = cached_site!(name: "site-b", host: "b.test")

    test_pid = self()
    handler = "live-page-test-#{System.unique_integer()}"

    :telemetry.attach_many(
      handler,
      [LivePage.settled_event(), LivePage.row_handed_event()],
      fn event, measurements, metadata, _config ->
        send(test_pid, {:telemetry, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    {:ok, site_a: site_a, site_b: site_b}
  end

  defp cached_site!(attrs) do
    site = create_site!(Keyword.put(attrs, :active, true))
    SiteState.save(Map.take(site, [:id, :name, :host, :priority, :active, :master]))
    site
  end

  defp broadcast(topic, payload) do
    message = %Phoenix.Socket.Broadcast{topic: topic, event: "updated", payload: payload}
    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, message)
  end

  defp settled do
    event = LivePage.settled_event()
    assert_receive {:telemetry, ^event, measurements, %{page: LivePageHostLive}}
    measurements
  end

  test "a site's page hears its own site and no other", %{conn: conn, site_a: a, site_b: b} do
    admin = create_user!(site_id: a.id)

    {:ok, view, _html} =
      live_isolated(conn, LivePageHostLive, session: %{"current_user" => admin})

    broadcast("rows:#{b.id}", :elsewhere)
    broadcast("rows:#{a.id}", :here)

    assert %{changes: 1, reads: 1} = settled()
    assert render(view) =~ ">1<"
    refute_received {:telemetry, _event, _measurements, _metadata}
  end

  test "a master on All sites hears every active site", %{conn: conn, site_a: a, site_b: b} do
    master = create_user!()

    {:ok, view, _html} =
      live_isolated(conn, LivePageHostLive,
        session: %{"current_user" => master, "all_sites" => true}
      )

    broadcast("rows:#{a.id}", :one)
    assert %{changes: 1} = settled()

    broadcast("rows:#{b.id}", :two)
    assert %{changes: 1} = settled()

    assert render(view) =~ ">2<"
  end

  test "a burst of changes is one read", %{conn: conn, site_a: a} do
    admin = create_user!(site_id: a.id)

    {:ok, view, _html} =
      live_isolated(conn, LivePageHostLive, session: %{"current_user" => admin})

    :sys.suspend(view.pid)
    Enum.each(1..5, &broadcast("rows:#{a.id}", &1))
    :sys.resume(view.pid)

    assert %{changes: 5, reads: 1} = settled()
    assert render(view) =~ ">1<"
  end

  test "a row of a listed resource is handed to its table", %{conn: conn, site_a: a} do
    admin = create_user!(site_id: a.id)

    {:ok, view, _html} =
      live_isolated(conn, LivePageHostLive, session: %{"current_user" => admin})

    notification = %Ash.Notifier.Notification{resource: Page, data: %{id: "row"}}

    capture_log(fn ->
      broadcast("rows:#{a.id}", notification)

      event = LivePage.row_handed_event()
      assert_receive {:telemetry, ^event, %{count: 1}, %{table: "pages-table", resource: Page}}
      assert %{changes: 1} = settled()
      assert render(view) =~ ">1<"
    end)
  end
end
