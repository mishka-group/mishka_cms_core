# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Dashboard.BoardTest do
  @moduledoc """
  An extension's page with a board of its own (`MishkaCmsCore.Dashboard.Board`): its cards come from
  its own event, are arranged under its own layout, and neither moves the dashboard's. The
  dashboard's board is `MishkaCmsCoreWeb.Test.DashboardHomeTest`'s.

  `async: false` — the event registry and the settings cache are process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Dashboard.{Board, Widget}
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Test.{BoardHostLive, Installer}

  @event "board_probe:cards"
  @layout "board_probe.overview"
  @topic "board_probe:sales"

  # A card that says what it was loaded with, and how it was asked.
  defmodule Sales do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "board_probe:cards"
    use Phoenix.Component

    @impl true
    def call(%{widgets: widgets} = state) do
      {:ok, card} =
        Widget.builder(%{
          id: "probe-sales",
          title: "Sales",
          component: {__MODULE__, :render},
          size: 2,
          lenses: ["orders", "money"],
          pubsub: ["board_probe:sales"],
          config: [
            %{key: "count", type: :integer, label: "Rows", default: 6, min: 1, max: 12},
            %{key: "tax", type: :boolean, label: "With tax", default: true}
          ]
        })

      {:reply, %{state | widgets: [card | widgets]}}
    end

    def load(user, config), do: load(user, config, nil)

    def load(_user, config, context) do
      loads = :counters.add(:persistent_term.get(__MODULE__), 1, 1)
      %{shown: inspect({loads, config["count"], config["tax"], context})}
    end

    def render(assigns), do: ~H"<p>{@data.shown}</p>"
  end

  defmodule Stock do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "board_probe:cards"
    use Phoenix.Component

    @impl true
    def call(%{widgets: widgets} = state) do
      {:ok, card} =
        Widget.builder(%{
          id: "probe-stock",
          title: "Stock",
          component: {__MODULE__, :render},
          priority: 200
        })

      {:ok, closed} =
        Widget.builder(%{
          id: "probe-payouts",
          title: "Payouts",
          component: {__MODULE__, :render},
          permission: "admin:dashboard:board_probe:payout"
        })

      {:reply, %{state | widgets: [card, closed | widgets]}}
    end

    def render(assigns), do: ~H"<p>Stock is fine</p>"
  end

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)

    :persistent_term.put(Sales, :counters.new(1, []))
    on_exit(fn -> :persistent_term.erase(Sales) end)

    Installer.register!(Sales, @event)
    Installer.register!(Stock, @event)

    %{user: create_user_with_permissions!(["admin:dashboard:board_probe:order"])}
  end

  defp board(conn, user, context \\ nil) do
    session = %{
      "current_user" => user,
      "event" => @event,
      "layout" => @layout,
      "context" => context
    }

    {:ok, view, _html} = live_isolated(conn, BoardHostLive, session: session)
    render_async(view)
    view
  end

  defp customize(view) do
    view |> element("button", "Customize") |> render_click()
    view
  end

  defp cards(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#dash-grid > [data-id]")
    |> LazyHTML.attribute("data-id")
  end

  defp loads, do: :counters.get(:persistent_term.get(Sales), 1)

  describe "a board of an extension's own" do
    test "draws the cards of its event that the viewer may see, and none of the dashboard's", %{
      conn: conn,
      user: user
    } do
      view = board(conn, user)

      assert cards(view) == ["probe-sales", "probe-stock"]
      refute view |> customize() |> has_element?("#tray-probe-payouts")
      refute Enum.any?(Widget.collect(user), &(&1.id == "probe-sales"))
    end

    test "is dragged, widened, thinned out and filled again, and is so on the next visit", %{
      conn: conn,
      user: user
    } do
      view = conn |> board(user) |> customize()

      view
      |> element("#dash-grid")
      |> render_hook("reorder", %{"ids" => ~w(probe-stock probe-sales)})

      view |> element("#dash-probe-sales button[phx-value-span='4']") |> render_click()
      assert cards(view) == ["probe-stock", "probe-sales"]

      view |> element("#dash-probe-stock button", "Hide") |> render_click()
      assert cards(view) == ["probe-sales"]
      assert has_element?(view, "#tray-probe-stock")

      later = board(conn, user)
      assert cards(later) == ["probe-sales"]
      assert has_element?(later, "#dash-probe-sales.col-span-4")

      later |> customize() |> element("#tray-probe-stock") |> render_click()

      later
      |> element("#dash-grid")
      |> render_hook("add_at", %{"id" => "probe-stock", "index" => 0})

      assert cards(later) == ["probe-stock", "probe-sales"]
    end

    test "is arranged apart from the dashboard, and from everybody else's", %{
      conn: conn,
      user: user
    } do
      {:ok, _saved} = Widget.save_layout(user, %{"order" => ["recent-activity"]})
      view = conn |> board(user) |> customize()
      view |> element("#dash-probe-stock button", "Hide") |> render_click()

      assert Widget.layout(user) == %{"order" => ["recent-activity"]}
      assert Widget.layout(user, @layout)["hidden"] == ["probe-stock"]

      somebody_else = create_user_with_permissions!(["admin:dashboard:board_probe:order"])
      assert conn |> board(somebody_else) |> cards() == ["probe-sales", "probe-stock"]
    end

    test "goes back to how it ships on Reset, its cards' settings with it", %{
      conn: conn,
      user: user
    } do
      view = conn |> board(user) |> customize()
      view |> element("#dash-probe-stock button", "Hide") |> render_click()
      render_change(view, "save_widget_config", %{"id" => "probe-sales", "count" => "9"})
      render_click(view, "reset")

      assert cards(view) == ["probe-sales", "probe-stock"]
      assert Widget.layout(user, @layout) == %{}
      assert %{"count" => 6} = config(user)
    end

    test "says so when every card is hidden", %{conn: conn, user: user} do
      {:ok, _saved} =
        Widget.save_layout(user, %{"hidden" => ~w(probe-sales probe-stock)}, @layout)

      assert conn |> board(user) |> render() =~ "No cards here."
    end
  end

  defp config(user) do
    user
    |> Widget.collect(@event)
    |> Enum.find(&(&1.id == "probe-sales"))
    |> Widget.config(user)
  end

  describe "a card's gear" do
    test "saves what the card takes and loads that card again", %{conn: conn, user: user} do
      view = board(conn, user)
      before = loads()

      render_change(view, "save_widget_config", %{
        "id" => "probe-sales",
        "count" => "9",
        "_unused_tax" => "",
        "tax" => "true",
        "_target" => ["count"]
      })

      assert render_async(view) =~ "{:ok, 9, true, nil}"
      assert loads() == before + 1
      assert %{"count" => 9, "tax" => true} = config(user)
    end

    test "writes nothing of a save that holds a value the card refuses", %{conn: conn, user: user} do
      view = board(conn, user)

      render_change(view, "save_widget_config", %{
        "id" => "probe-sales",
        "count" => "many",
        "tax" => "false"
      })

      assert %{"count" => 6, "tax" => true} = config(user)
    end

    test "cannot name a card the viewer does not see", %{conn: conn, user: user} do
      view = board(conn, user)
      before = loads()

      render_change(view, "save_widget_config", %{"id" => "probe-payouts", "count" => "9"})

      assert loads() == before
    end
  end

  describe "the page around it" do
    test "hands its cards a context, and another one when it changes", %{conn: conn, user: user} do
      view = board(conn, user, %{store: "one"})
      assert render(view) =~ "%{store: &quot;one&quot;}"

      render_click(view, "show", %{"store" => "two"})
      assert render_async(view) =~ "%{store: &quot;two&quot;}"
    end

    test "keeps its own events, and hears what its cards listen to after them", %{
      conn: conn,
      user: user
    } do
      view = board(conn, user)
      before = loads()

      render_click(view, "of_the_page")
      assert has_element?(view, "#left", "1")

      Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @topic, sold())

      render_async(view)
      assert has_element?(view, "#left", "2")
      assert loads() == before + 1

      for event <- Board.events() -- ~w(reorder add_at set_span save_widget_config hide add),
          do: render_click(view, event)

      assert has_element?(view, "#left", "2")
    end

    test "names both the event and the layout of a board that is not the dashboard's" do
      socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, current_user: %{id: "u"}}}

      assert_raise KeyError, fn -> Board.attach(socket, event: @event) end
      assert_raise KeyError, fn -> Board.attach(socket, layout: @layout) end
    end
  end

  # A card that names no lens.
  defmodule Notes do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "board_probe:cards"
    use Phoenix.Component

    @impl true
    def call(%{widgets: widgets} = state) do
      {:ok, card} =
        Widget.builder(%{
          id: "probe-notes",
          title: "Notes",
          component: {__MODULE__, :render},
          priority: 300
        })

      {:reply, %{state | widgets: [card | widgets]}}
    end

    def render(assigns), do: ~H"<p>A note</p>"
  end

  describe "a board with lenses, and a card that is always there" do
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
        SiteState.clear()
      end)

      Installer.register!(Notes, @event)

      user =
        create_user_with_permissions!(["admin:dashboard:board_probe:order"], site_id: site.id)

      conn =
        conn
        |> Map.put(:host, "localhost")
        |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
        |> Plug.Test.init_test_session(%{})
        |> AshAuthentication.Plug.Helpers.store_in_session(user)

      %{conn: conn, user: user}
    end

    defp page(conn, address) do
      {:ok, view, _html} = live(conn, address)
      render_async(view)
      view
    end

    defp choose(view, label) do
      view |> element("#dash-lenses a", label) |> render_click()
      render_async(view)
      view
    end

    test "shows everything first, and a lens its own cards with the one that is always there", %{
      conn: conn
    } do
      view = page(conn, "/_board")
      assert cards(view) == ["probe-sales", "probe-stock", "probe-notes"]
      assert has_element?(view, "#dash-lenses a[aria-current]", "Everything")

      choose(view, "Money")
      assert_patch(view, "/_board?lens=money")
      assert cards(view) == ["probe-sales", "probe-stock"]
      assert has_element?(view, "#dash-lenses a[aria-current]", "Money")

      choose(view, "Nothing")
      assert cards(view) == ["probe-stock"]

      choose(view, "Everything")
      assert_patch(view, "/_board")
      assert cards(view) == ["probe-sales", "probe-stock", "probe-notes"]
    end

    test "opens on the lens in its address, keeps the other params, and forgives a wrong name", %{
      conn: conn
    } do
      view = page(conn, "/_board?range=7d&lens=money")
      assert cards(view) == ["probe-sales", "probe-stock"]

      choose(view, "Orders")
      assert_patch(view, "/_board?range=7d&lens=orders")

      for wrong <- ["lens=gone", "lens[]=money"],
          do: assert(length(cards(page(conn, "/_board?" <> wrong))) == 3)
    end

    test "loads a card when a lens first shows it, and once", %{conn: conn} do
      before = loads()
      view = page(conn, "/_board?lens=nothing")
      Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @topic, sold())
      render_async(view)
      assert loads() == before

      view |> choose("Money") |> choose("Nothing") |> choose("Orders")
      assert loads() == before + 1
    end

    test "draws every card while it is arranged, and a lens leaves the layout alone", %{
      conn: conn,
      user: user
    } do
      view = conn |> page("/_board?lens=nothing") |> customize()
      assert cards(view) == ["probe-sales", "probe-stock", "probe-notes"]

      order = ~w(probe-notes probe-stock probe-sales)
      view |> element("#dash-grid") |> render_hook("reorder", %{"ids" => order})
      view |> element("button", "Done") |> render_click()

      assert cards(view) == ["probe-stock"]
      assert Widget.layout(user, "board_probe.lenses") == %{"order" => order}
      assert cards(choose(view, "Everything")) == order
    end

    test "moves and widens the card that is always there, and does not hide it", %{
      conn: conn,
      user: user
    } do
      hidden = %{"hidden" => ["probe-stock", "probe-notes"]}
      {:ok, _saved} = Widget.save_layout(user, hidden, "board_probe.lenses")

      view = conn |> page("/_board") |> customize()
      assert cards(view) == ["probe-sales", "probe-stock"]
      assert has_element?(view, "#dash-probe-stock[data-always]")
      refute has_element?(view, "#dash-probe-stock button", "Hide")
      assert has_element?(view, "#dash-probe-sales:not([data-always]) button", "Hide")
      refute has_element?(view, "#tray-probe-stock")

      view |> element("#dash-tray") |> render_hook("hide", %{"id" => "probe-stock"})
      view |> element("#dash-probe-stock button[phx-value-span='6']") |> render_click()

      view
      |> element("#dash-grid")
      |> render_hook("reorder", %{"ids" => ~w(probe-stock probe-sales)})

      assert cards(page(conn, "/_board")) == ["probe-stock", "probe-sales"]
      assert has_element?(view, "#dash-probe-stock.col-span-6")
    end
  end

  defp sold,
    do: %Phoenix.Socket.Broadcast{topic: @topic, event: "sold", payload: %{}}
end
