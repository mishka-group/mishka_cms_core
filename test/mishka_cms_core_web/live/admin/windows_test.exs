# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.WindowsHostLive do
  @moduledoc false
  use Phoenix.LiveView

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(:paid, 0)
      |> assign(:left, 0)
      |> assign(:form_round, 0)
      |> Windows.attach(start_over: :form_round, outside: ["search-"])

    {:ok, new_socket}
  end

  @impl true
  def handle_event("pay", _params, socket) do
    confirm = [title: "Pay out now?", tone: :warn, confirm_label: "Pay out"]
    {:noreply, Ask.ask(socket, confirm, nil, "do_pay")}
  end

  def handle_event("erase", _params, socket) do
    confirm = [title: "Erase?", answer: "lamp", cancel_event: "leave"]
    {:noreply, Ask.ask(socket, confirm, nil, "do_pay")}
  end

  def handle_event("archive", _params, socket) do
    confirm = [
      title: "Archive it?",
      confirm_label: "Archive it",
      reason: [label: "Why", placeholder: "No longer needed", required: true]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_archive", %{"id" => "7"})}
  end

  def handle_event("do_archive", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, assign(socket, :left, "#{id}:#{reason}")}

  def handle_event("do_pay", _params, socket), do: {:noreply, update(socket, :paid, &(&1 + 1))}
  def handle_event("leave", _params, socket), do: {:noreply, update(socket, :left, &(&1 + 1))}
  def handle_event("open", %{"id" => id}, socket), do: {:noreply, Windows.open(socket, id)}

  def handle_event("open_drawer", %{"id" => id}, socket),
    do: {:noreply, Windows.open(socket, id, :drawer)}

  @impl true
  def handle_info({:form_dirty, _id, _dirty?}, socket), do: {:noreply, assign(socket, :left, -1)}

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <p id="state">paid={@paid} left={@left} round={@form_round}</p>
      <Windows.drawer id="rule-drawer" title="Change the rule">
        <p id="drawer-body">The rule's form</p>
      </Windows.drawer>
      <Ask.window question={@question} />
    </div>
    """
  end
end

defmodule MishkaCmsCoreWeb.Live.Admin.WindowsTest do
  @moduledoc """
  A page's own button asks before it acts (`MishkaCmsCoreWeb.Live.Admin.Ask`), and a window the page
  opens from the server asks "Discard your changes?" before a form with changes in it closes
  (`MishkaCmsCoreWeb.Live.Admin.Windows`).
  """
  use MishkaCmsCore.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Live.Admin.WindowsHostLive

  setup %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, WindowsHostLive)
    {:ok, view: view}
  end

  defp state(view), do: view |> element("#state") |> render()

  describe "a question that asks why" do
    test "keeps the window open while a needed reason is empty", %{view: view} do
      render_click(view, "archive")
      assert has_element?(view, "[data-role=admin-question-reason]")

      render_submit(view, "question_confirm", %{"reason" => "  "})
      assert render(view) =~ "Please say why, in a few words."
      assert state(view) =~ "left=0"
    end

    test "hands the words typed to the kept event", %{view: view} do
      render_click(view, "archive")
      render_change(view, "question_typed", %{"reason" => "Replaced"})
      render_submit(view, "question_confirm", %{"reason" => " Replaced "})

      refute has_element?(view, "[data-role=admin-question]")
      assert state(view) =~ "left=7:Replaced"
    end
  end

  describe "a question" do
    test "runs its event only when the window's button answers it", %{view: view} do
      render_click(view, "pay")
      assert has_element?(view, "[data-role=gervaz-question]")
      assert state(view) =~ "paid=0"

      render_submit(view, "question_confirm", %{})
      refute has_element?(view, "[data-role=gervaz-question]")
      assert state(view) =~ "paid=1"
    end

    test "Cancel closes it and runs nothing", %{view: view} do
      render_click(view, "pay")
      render_click(view, "question_cancel", %{})

      refute has_element?(view, "[data-role=gervaz-question]")
      assert state(view) =~ "paid=0"
    end

    test "a word to type refuses a wrong one, and its cancel event runs on Cancel", %{view: view} do
      render_click(view, "erase")
      render_change(view, "question_typed", %{"answer" => "Lamp"})
      render_submit(view, "question_confirm", %{})

      assert has_element?(view, "[data-role=gervaz-question]")
      assert state(view) =~ "paid=0"

      render_click(view, "question_cancel", %{})
      assert state(view) =~ "paid=0 left=1"
    end
  end

  describe "a window" do
    test "opens and, with nothing typed, closes at once", %{view: view} do
      render_click(view, "open", %{"id" => "price-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window"})

      render_click(view, "close_window", %{"id" => "price-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window", js: js})
      assert js =~ "hide"
      refute has_element?(view, "[data-role=gervaz-question]")
    end

    test "with changes asks first, and Discard closes it and starts its form over", %{view: view} do
      render_click(view, "open", %{"id" => "price-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window"})

      send(view.pid, {:form_dirty, "price-form", true})
      render_click(view, "close_window", %{"id" => "price-window"})

      assert has_element?(view, "[data-role=gervaz-question]")
      refute_push_event(view, "gervaz:exec-js", %{target: "price-window"})

      render_submit(view, "question_confirm", %{})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window", js: js})
      assert js =~ "hide"
      assert state(view) =~ "round=1"
    end

    test "a close for a window that is not open does nothing", %{view: view} do
      render_click(view, "close_window", %{"id" => "price-window"})
      refute_push_event(view, "gervaz:exec-js", %{target: "price-window"})
    end

    test "a form outside every window is left to the page", %{view: view} do
      send(view.pid, {:form_dirty, "search-form", true})
      assert state(view) =~ "left=-1"
    end
  end

  describe "a drawer" do
    test "is drawn with its body, and its close asks the page", %{view: view} do
      assert has_element?(view, "#drawer-body", "The rule's form")
      assert view |> element("#rule-drawer-close") |> render() =~ "close_window"
    end

    test "opens and closes with the drawer's own motion", %{view: view} do
      render_click(view, "open_drawer", %{"id" => "rule-drawer"})
      assert_push_event(view, "gervaz:exec-js", %{target: "rule-drawer", js: opened})
      assert opened =~ "translate-x-full"

      render_click(view, "close_window", %{"id" => "rule-drawer"})
      assert_push_event(view, "gervaz:exec-js", %{target: "rule-drawer", js: closed})
      assert closed =~ "translate-x-full"
      refute closed =~ "scale-95"
    end

    test "with changes asks first, as a window does", %{view: view} do
      render_click(view, "open_drawer", %{"id" => "rule-drawer"})
      send(view.pid, {:form_dirty, "rule-form", true})
      render_click(view, "close_window", %{"id" => "rule-drawer"})

      assert has_element?(view, "[data-role=gervaz-question]")
    end
  end
end
