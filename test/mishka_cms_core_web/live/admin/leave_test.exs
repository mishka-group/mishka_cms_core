# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.LeaveTest do
  @moduledoc """
  What a page tells `MishkaCmsCoreWeb.Live.Admin.Leave` of its forms: the parameters of its address
  that draw them, what is typed on it, and what it opens, draws anew or loads itself. The core's own
  pages, which tell nothing, are in `unsaved_changes_test.exs` and `detail_windows_ask_test.exs`.
  """
  use MishkaCmsCore.ConnCase, async: true

  import Phoenix.LiveViewTest

  @guard "#admin-leave-guard"
  @question "[data-role=gervaz-question]"
  @named "/_leave/named"
  @own "/_leave/own"
  @plain "/_leave/plain"

  defp visit(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  # What a gervaz form tells its page as it is changed.
  defp change(view, form_id) do
    send(view.pid, {:form_dirty, form_id, true})
    view
  end

  defp typed_window(view) do
    render_click(view, "window")
    change(view, "price-form")
  end

  defp leave(view, to, how \\ []) do
    params = Map.new(how, fn {key, value} -> {to_string(key), value} end)
    view |> element(@guard) |> render_hook("leaving", Map.put(params, "to", to))
    view
  end

  defp back(view, to), do: leave(view, to, step: true, patch: true)

  defp discard(view), do: render_submit(view, "question_confirm", %{})
  defp keep(view), do: render_click(view, "question_cancel", %{})
  defp asks?(view), do: has_element?(view, @question, "Discard your changes?")
  defp armed?(view), do: has_element?(view, @guard <> "[data-armed=true]")
  defp state(view), do: view |> element("#state") |> render()

  describe "a page that names the parameters that draw its forms" do
    test "asks before one of them changes, by a link and by Back", %{conn: conn} do
      view = conn |> visit(@named <> "?tab=settings") |> change("settings-1")

      for how <- [[patch: true], [patch: true, step: true]] do
        leave(view, @named <> "?tab=runs", how)
        assert asks?(view)
        keep(view)
        assert armed?(view)
      end

      leave(view, @named <> "?tab=runs", patch: true)
      discard(view)
      assert_patch(view, @named <> "?tab=runs")
      refute armed?(view)
    end

    test "goes at once to an address that keeps them, over a window too", %{conn: conn} do
      view = conn |> visit(@named <> "?tab=settings") |> change("settings-1") |> typed_window()

      back(view, @named <> "?page=2&tab=settings")
      assert_push_event(view, "pb:leave-step", %{})
      refute asks?(view)
      assert state(view) =~ "windows=1"

      render_patch(view, @named <> "?page=2&tab=settings")
      assert armed?(view)
    end

    test "asks before the same address is loaded as a new page", %{conn: conn} do
      view = conn |> visit(@named <> "?tab=settings") |> change("settings-1")

      leave(view, @named <> "?tab=settings")
      assert asks?(view)
    end

    test "Discard starts the form of a window over", %{conn: conn} do
      view = conn |> visit(@named) |> typed_window() |> back(@named <> "?new=1")
      assert has_element?(view, @question, "What you typed in this window is lost.")
      refute_push_event(view, "pb:leave-step", %{}, 0)

      discard(view)
      assert_push_event(view, "pb:leave-step", %{})
      assert state(view) =~ "round=1 windows=0"
      refute armed?(view)
    end

    test "an address that opens under the question takes it along, and the window it was about",
         %{conn: conn} do
      view = conn |> visit(@named) |> typed_window() |> back(@named <> "?new=1")
      assert asks?(view)

      render_patch(view, @named <> "?new=1")
      refute asks?(view)
      assert state(view) =~ "round=1 windows=0"

      view |> change("settings-1") |> back(@named)
      assert asks?(view)

      render_patch(view, @named)
      refute asks?(view)
      refute armed?(view)
    end
  end

  describe "a page that names nothing" do
    test "asks over a window alone while its path stays", %{conn: conn} do
      view = conn |> visit(@plain) |> change("settings-1")

      leave(view, @plain <> "?tab=runs", patch: true)
      assert_patch(view, @plain <> "?tab=runs")
      assert armed?(view)

      view |> typed_window() |> leave(@plain, patch: true)
      assert asks?(view)
    end
  end

  describe "a page that says itself what is typed" do
    test "keeps it over a change of its address, and drops it by Discard", %{conn: conn} do
      view = visit(conn, @own)
      refute armed?(view)

      render_click(view, "type", %{"text" => "Spring"})
      assert armed?(view)

      render_patch(view, @own <> "?tab=runs")
      assert armed?(view)

      leave(view, @own, patch: true)
      assert has_element?(view, @question, "on this page is lost.")
      discard(view)
      assert_patch(view, @own)
      refute state(view) =~ "Spring"
      refute armed?(view)
    end

    test "holds its links alone when Back opens them as they were typed", %{conn: conn} do
      assert conn |> visit(@own) |> has_element?(@guard <> "[data-forms=false]")
      assert conn |> visit(@named) |> has_element?(@guard <> "[data-forms=true]")
    end
  end

  describe "what a page does itself" do
    test "an address it opens asks as a link does", %{conn: conn} do
      view = visit(conn, @named)
      render_click(view, "open", %{"to" => @named <> "?tab=runs"})
      assert_patch(view, @named <> "?tab=runs")

      view |> change("settings-1") |> render_click("open", %{"to" => @named})
      assert asks?(view)
      discard(view)
      assert_patch(view, @named)
    end

    test "a form drawn anew counts no more", %{conn: conn} do
      view = conn |> visit(@named) |> change("settings-1")
      assert armed?(view)

      render_click(view, "anew")
      refute armed?(view)
    end

    test "a save lets the browser's guard go before the page does", %{conn: conn} do
      view = conn |> visit(@named) |> change("settings-1")
      render_click(view, "let_go")

      assert_push_event(view, "gervaz:exec-js", %{target: "admin-leave-guard", js: js})
      assert [["set_attr", %{"attr" => ["data-armed", "false"]}]] = JSON.decode!(js)
    end
  end
end
