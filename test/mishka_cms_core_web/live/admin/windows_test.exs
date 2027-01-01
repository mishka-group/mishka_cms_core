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
      <Windows.drawer id="step-drawer" title="Change the step" />
      <Windows.drawer id="note-drawer" title="Change the note" />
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

      # The hook gives the focus back to what asked, as the window closes.
      assert has_element?(
               view,
               "[data-role=admin-question][phx-hook$=QuestionFocus][data-focus='#admin-question-reason']"
             )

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

    test "asks before Cancel or Escape takes the words, and Keep editing brings them back",
         %{view: view} do
      render_click(view, "archive")
      render_change(view, "question_typed", %{"reason" => "Replaced"})
      render_click(view, "question_cancel", %{})

      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
      assert has_element?(view, "[data-role=admin-question-reason]", "Replaced")

      # Escape belongs to the question on top: the window under it hears none.
      refute has_element?(view, "[data-role=admin-question][phx-window-keydown]")

      render_click(view, "question_cancel", %{})
      refute has_element?(view, "[data-role=gervaz-question]")
      assert has_element?(view, "[data-role=admin-question-reason]", "Replaced")

      render_submit(view, "question_confirm", %{"reason" => "Replaced"})
      assert state(view) =~ "left=7:Replaced"
    end

    test "Discard closes both and runs nothing", %{view: view} do
      render_click(view, "archive")
      render_change(view, "question_typed", %{"reason" => "Replaced"})
      render_click(view, "question_cancel", %{})
      render_submit(view, "question_confirm", %{})

      refute has_element?(view, "[data-role=gervaz-question]")
      refute has_element?(view, "[data-role=admin-question]")
      assert state(view) =~ "left=0"
    end

    test "closes at once with nothing typed, spaces alone included", %{view: view} do
      for typed <- [nil, "   "] do
        render_click(view, "archive")
        if typed, do: render_change(view, "question_typed", %{"reason" => typed})
        render_click(view, "question_cancel", %{})

        refute has_element?(view, "[data-role=gervaz-question]")
        refute has_element?(view, "[data-role=admin-question]")
      end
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

    test "a close for a window the page does not track still hides it", %{view: view} do
      render_click(view, "close_window", %{"id" => "price-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window", js: js})
      assert js =~ "hide"
      refute has_element?(view, "[data-role=gervaz-question]")
    end

    test "a close for an untracked window leaves an open window's changes alone", %{view: view} do
      render_click(view, "open", %{"id" => "price-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "price-window"})
      send(view.pid, {:form_dirty, "price-form", true})

      render_click(view, "close_window", %{"id" => "other-window"})
      assert_push_event(view, "gervaz:exec-js", %{target: "other-window", js: js})
      assert js =~ "hide"

      render_click(view, "close_window", %{"id" => "price-window"})
      assert has_element?(view, "[data-role=gervaz-question]")
    end

    test "a form outside every window is left to the page", %{view: view} do
      send(view.pid, {:form_dirty, "search-form", true})
      assert state(view) =~ "left=-1"
    end
  end

  describe "Escape" do
    @panels ~w(rule-drawer step-drawer note-drawer)

    # Every panel of a page hears the key, in the order they are drawn, and a question last.
    defp press_escape(view) do
      question? = has_element?(view, "#admin-question")

      for id <- @panels,
          do: view |> element("##{id}-panel") |> render_keydown(%{"key" => "Escape"})

      if question?, do: view |> element("#admin-question") |> render_keydown(%{"key" => "Escape"})
      render(view)
    end

    defp open_drawers(view, ids) do
      for id <- ids do
        render_click(view, "open_drawer", %{"id" => id})
        assert_push_event(view, "gervaz:exec-js", %{target: ^id})
      end
    end

    defp refute_closed(view, ids) do
      for id <- ids, do: refute_push_event(view, "gervaz:exec-js", %{target: ^id}, 0)
    end

    test "closes the window opened last, wherever it is drawn, and one more a press", %{
      view: view
    } do
      open_drawers(view, ["note-drawer", "rule-drawer", "step-drawer"])

      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "step-drawer", js: js})
      assert js =~ "hide"
      refute_closed(view, @panels)

      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "rule-drawer"})
      refute_closed(view, @panels)

      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "note-drawer"})
      refute_closed(view, @panels)
    end

    test "closes a window opened after the last press, though it is drawn first", %{view: view} do
      open_drawers(view, ["step-drawer", "note-drawer"])
      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "note-drawer"})

      open_drawers(view, ["rule-drawer"])
      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "rule-drawer"})
      refute_closed(view, @panels)
    end

    test "answers the question over a window and leaves the window", %{view: view} do
      open_drawers(view, ["rule-drawer", "step-drawer"])
      send(view.pid, {:form_dirty, "step-form", true})

      press_escape(view)
      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")

      press_escape(view)
      refute has_element?(view, "[data-role=gervaz-question]")
      refute_closed(view, @panels)

      press_escape(view)
      assert has_element?(view, "[data-role=gervaz-question]")
    end

    test "still closes a window the page does not track", %{view: view} do
      press_escape(view)
      assert_push_event(view, "gervaz:exec-js", %{target: "rule-drawer", js: js})
      assert js =~ "hide"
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

defmodule MishkaCmsCoreWeb.Live.Admin.InlineTabTest do
  @moduledoc """
  A page whose inline form on a tab holds changes asks "Discard your changes?" before it changes
  tab (`MishkaCmsCoreWeb.Live.Admin.Windows`'s `inline:` and `RecordPage.tabs/1`'s `guard`); with
  nothing held its tabs are plain links that change at once.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Admin

  @path "/admin/dashboard/_probe/inline"

  setup :serve_localhost!

  setup %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "?tab=settings")
    {:ok, view: view}
  end

  defp state(view), do: view |> element("#state") |> render()

  test "while it holds nothing, the tabs are plain links", %{view: view} do
    assert has_element?(
             view,
             ~s(a[data-testid=record-tabs-overview][href="#{@path}?tab=overview"])
           )

    refute has_element?(view, "button[data-testid=record-tabs-overview]")
  end

  test "with changes, a tab asks first; Keep editing stays, Discard changes the tab", %{
    view: view
  } do
    send(view.pid, {:form_dirty, "settings-form-0", true})
    assert state(view) =~ "heard=1 dirty=true tab=settings"

    tab = element(view, "button[data-testid=record-tabs-overview]")
    assert render(tab) =~ "change_tab"

    render_click(tab)
    assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")

    render_click(view, "question_cancel", %{})
    refute has_element?(view, "[data-role=gervaz-question]")
    assert state(view) =~ "dirty=true tab=settings"

    render_click(tab)
    render_submit(view, "question_confirm", %{})
    assert_patch(view, @path <> "?tab=overview")
    assert state(view) =~ "dirty=false tab=overview"
  end

  test "with nothing held, a tab change goes at once", %{view: view} do
    render_click(view, "change_tab", %{"to" => @path <> "?tab=overview"})
    assert_patch(view, @path <> "?tab=overview")
    refute has_element?(view, "[data-role=gervaz-question]")
  end

  test "an address outside the app changes nothing", %{view: view} do
    send(view.pid, {:form_dirty, "settings-form-0", false})
    render_click(view, "change_tab", %{"to" => "//elsewhere.test/x"})
    assert state(view) =~ "tab=settings"
  end

  test "a saved form holds nothing any more", %{view: view} do
    send(view.pid, {:form_dirty, "settings-form-0", true})
    send(view.pid, {:form_dirty, "settings-form-0", false})
    assert state(view) =~ "heard=2 dirty=false"
  end
end
