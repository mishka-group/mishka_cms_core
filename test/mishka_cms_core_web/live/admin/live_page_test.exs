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
      |> LivePage.follow(&["rows:#{&1}"], every: session["every"] || 0)

    {:ok, new_socket}
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    tables = %{Page => "pages-table"}
    {:noreply, LivePage.heard_row(socket, message, tables, &read_again/1)}
  end

  defp read_again(socket), do: Phoenix.Component.update(socket, :reads, &(&1 + 1))

  @impl true
  def render(assigns) do
    ~H"""
    <p id="reads">{@reads}</p>
    <LivePage.live_toggle held={@live_held} />
    <LivePage.live_band held={@live_held} />
    <LivePage.countdown id="ends" at={~U[2999-01-01 00:00:00Z]} done="Expired" />
    <LivePage.countdown id="soon" at={DateTime.add(DateTime.utc_now(), 600)} warn={3600} />
    <LivePage.countdown id="later" at={DateTime.add(DateTime.utc_now(), 7200)} warn={3600} />
    <LivePage.countdown
      id="worded"
      at={DateTime.add(DateTime.utc_now(), 180_300)}
      seconds="%{s} s"
      minutes="%{m} min"
      hours="%{h} h %{m} min"
      text="Ends in %{time}"
    />
    <LivePage.countdown
      id="far"
      at={DateTime.add(DateTime.utc_now(), 400_000)}
      hours="%{h} h %{m} min"
      within={259_200}
      data-testid="far"
    >
      4 days
    </LivePage.countdown>
    <button id="copy" phx-click={LivePage.copy("#48,214")}>Copy</button>
    """
  end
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
      [LivePage.settled_event(), LivePage.row_handed_event(), LivePage.released_event()],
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

  test "with a least time between reads, a site that never rests is read once and then waits", %{
    conn: conn,
    site_a: a
  } do
    admin = create_user!(site_id: a.id)
    session = %{"current_user" => admin, "every" => :timer.hours(1)}
    {:ok, view, _html} = live_isolated(conn, LivePageHostLive, session: session)

    broadcast("rows:#{a.id}", :first)
    assert %{changes: 1, wait: 0} = settled()

    for change <- 1..50 do
      broadcast("rows:#{a.id}", change)
      render(view)
    end

    assert view |> element("#reads") |> render() =~ ">1<"
    refute_received {:telemetry, _event, _measurements, _metadata}

    view |> element("[data-testid=live-toggle]") |> render_click()
    send(view.pid, :mishka_cms_live_page)
    assert view |> element("#reads") |> render() =~ ">1<"

    view |> element("[data-testid=live-band-resume]") |> render_click()
    assert %{changes: 50, reads: 1, wait: wait} = settled()
    assert wait > 0
    assert view |> element("#reads") |> render() =~ ">2<"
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

  test "a held page counts what it hears and applies it once on Resume", %{conn: conn, site_a: a} do
    admin = create_user!(site_id: a.id)

    {:ok, view, _html} =
      live_isolated(conn, LivePageHostLive, session: %{"current_user" => admin})

    view |> element("[data-testid=live-toggle]") |> render_click()
    assert has_element?(view, "[data-testid=live-toggle]", "Updates paused")

    broadcast("rows:#{a.id}", :one)
    broadcast("rows:#{a.id}", :two)

    assert has_element?(view, "[data-testid=live-band]", "2 changes wait.")
    assert view |> element("#reads") |> render() =~ ">0<"
    refute_received {:telemetry, _event, _measurements, _metadata}

    view |> element("[data-testid=live-band-resume]") |> render_click()

    released = LivePage.released_event()
    assert_receive {:telemetry, ^released, %{changes: 2}, %{page: LivePageHostLive}}
    assert %{changes: 2, reads: 1} = settled()
    assert view |> element("#reads") |> render() =~ ">1<"
    refute has_element?(view, "[data-testid=live-band]")
    assert has_element?(view, "[data-testid=live-toggle]", "Live updates")
  end

  test "a countdown is sent once with its end, and Copy dispatches the text", %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, LivePageHostLive, session: %{})

    countdown = view |> element("#ends") |> render()
    assert countdown =~ ~s(datetime="2999-01-01T00:00:00Z")
    assert countdown =~ ~s(phx-hook="Countdown")
    assert view |> element("#copy") |> render() =~ "mishka:copy"
  end

  test "a countdown with warn carries its threshold, and is drawn warning when under it", %{
    conn: conn
  } do
    {:ok, view, _html} = live_isolated(conn, LivePageHostLive, session: %{})

    assert has_element?(view, ~s(#soon[data-warn="3600"][data-warning]))
    assert has_element?(view, ~s(#later[data-warn="3600"]))
    refute has_element?(view, "#later[data-warning]")
    refute has_element?(view, "#ends[data-warn]")
  end

  test "a countdown carries the page's words and draws them first, else English", %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, LivePageHostLive, session: %{})

    assert has_element?(
             view,
             ~s(#worded[data-seconds="%{s} s"][data-minutes="%{m} min"][data-hours="%{h} h %{m} min"]),
             ~r/^Ends in 50 h \d+ min$/
           )

    assert has_element?(view, ~s(#worded[data-text="Ends in %{time}"]))
    refute has_element?(view, "#worded[data-days]")
    assert has_element?(view, "#later", ~r/^1h \d+m$|^2h 0m$/)
    refute has_element?(view, "#later[data-hours]")

    assert has_element?(view, ~s([data-testid=far][data-within="259200"]), ~r/^\s*4 days\s*$/)
  end
end
