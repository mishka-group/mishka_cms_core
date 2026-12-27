# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.WindowPressOutsideTest do
  @moduledoc """
  A press beside a shared window of the admin: one with a field stays with what is typed in it until
  its X, Cancel or Escape, and one with nothing to lose closes.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.PressOutside
  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.CoreComponents
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaCmsCoreWeb.Live.Admin.Components.{DetailModal, SkipQuestion}

  defp modal(body) do
    assigns = %{body: Phoenix.HTML.raw(body)}

    rendered_to_string(~H"""
    <CoreComponents.modal id="box">{@body}</CoreComponents.modal>
    """)
  end

  defp detail(body, confirm_close \\ nil) do
    assigns = %{body: Phoenix.HTML.raw(body), confirm_close: confirm_close}

    rendered_to_string(~H"""
    <DetailModal.shell
      id="box"
      icon="hero-map-pin"
      title="A site"
      active_tab="one"
      tab_event="tab"
      close_event="close_box"
      confirm_close={@confirm_close}
    >
      {@body}
    </DetailModal.shell>
    """)
  end

  for {name, field} <- [
        input: ~s(<form phx-change="validate"><input name="name"></form>),
        textarea: ~s(<textarea name="note"></textarea>),
        select: ~s(<form><select name="kind"></select></form>),
        editor: ~s(<div contenteditable="true"></div>)
      ] do
    test "a modal and a details window with a field stay (#{name})" do
      assert press_outside(modal(unquote(field)), "#box-container") == []
      assert press_outside(detail(unquote(field)), "#box-container") == []
    end
  end

  test "one that only shows something, or asks yes or no, closes" do
    hidden = ~s(<form phx-submit="yes"><input type="hidden" name="id"></form>)

    for body <- [~s(<p>Archived</p><button phx-click="yes">Yes</button>), hidden, ""] do
      assert press_outside(modal(body), "#box-container") != []
      assert "push" in press_outside(detail(body), "#box-container")
    end
  end

  test "a table's filter and page size are not a field to lose" do
    table =
      ~s(<form phx-change="filter"><input name="q"></form>) <>
        ~s(<form phx-change="change_page_size"><select name="size"></select></form>)

    assert press_outside(modal(table), "#box-container") != []
    assert press_outside(detail(table), "#box-container") != []
    assert press_outside(modal(table <> "<textarea></textarea>"), "#box-container") == []
  end

  test "a window with a field and no button that closes it closes by the press" do
    box = fn button ->
      assigns = %{
        away: CoreComponents.close_outside("#box", "data-close"),
        close: Phoenix.LiveView.JS.push("close"),
        button: Phoenix.HTML.raw(button)
      }

      rendered_to_string(~H"""
      <div id="box" data-close={@close} phx-click-away={@away}><input name="name" />{@button}</div>
      """)
    end

    assert press_outside(box.(""), "#box") == ["push"]
    assert press_outside(box.(~s(<button phx-click="data-close">X</button>)), "#box") == []
  end

  test "Escape and the X close one with a field" do
    for html <- [modal(~s(<input name="name">)), detail(~s(<input name="name">))] do
      page = LazyHTML.from_document(html)

      assert [_js] =
               page
               |> LazyHTML.query("[phx-key=escape]")
               |> LazyHTML.attribute("phx-window-keydown")

      assert [_js] =
               page
               |> LazyHTML.query("button[aria-label=close]")
               |> LazyHTML.attribute("phx-click")
    end
  end

  test "a window the page closes sends its request, and with a field a press beside it does not" do
    request = Windows.ask_close("box", :modal)
    field = ~s(<input name="name">)

    boxes = fn body ->
      assigns = %{body: Phoenix.HTML.raw(body), request: request}

      [
        rendered_to_string(~H"""
        <CoreComponents.modal id="box" request_close={@request}>{@body}</CoreComponents.modal>
        """),
        rendered_to_string(~H"""
        <DetailModal.shell
          id="box"
          icon="hero-map-pin"
          title="A site"
          active_tab="one"
          tab_event="tab"
          request_close={@request}
        >
          {@body}
        </DetailModal.shell>
        """)
      ]
    end

    for html <- boxes.(field) do
      page = LazyHTML.from_document(html)
      assert press_outside(html, "#box-container") == []

      for {box, binding} <- [
            {"[phx-key=escape]", "phx-window-keydown"},
            {"button[aria-label=close]", "phx-click"}
          ] do
        assert [js] = page |> LazyHTML.query(box) |> LazyHTML.attribute(binding)
        assert [["push", %{"event" => "close_window", "value" => value}]] = JSON.decode!(js)
        assert value == %{"id" => "box", "kind" => "modal"}
      end
    end

    for html <- boxes.("<p>Archived</p>"),
        do: assert(press_outside(html, "#box-container") == ["push"])
  end

  test "a details window whose form holds changes stays" do
    assert press_outside(detail("", true), "#box-container") == []
  end

  test "a question with a reason is closed by its Cancel, not by a press beside it" do
    question = %{
      title: "Turn it off?",
      body: nil,
      tone: :danger,
      confirm_label: "Turn off",
      cancel_label: nil,
      error: nil,
      typed: "Half a reason",
      reason: %{label: "Why", required: true, placeholder: nil}
    }

    assert closing(render_component(&Ask.window/1, question: question), "question_cancel") ==
             ["button"]

    skip = [id: "skip", title: "Skip?", on_confirm: "skip", on_cancel: "skip_cancel"]

    assert closing(render_component(&SkipQuestion.window/1, skip), "skip_cancel") == ["button"]
  end

  # The elements a press on which cancels.
  defp closing(html, event) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[phx-click=#{event}]")
    |> LazyHTML.tag()
  end
end
