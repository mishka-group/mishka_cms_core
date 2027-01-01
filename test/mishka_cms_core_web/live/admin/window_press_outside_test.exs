# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.WindowPressOutsideTest do
  @moduledoc """
  A press on the shade of a shared window of the admin does what its X does: with `request_close`
  the page is asked, which asks "Discard your changes?" while something was typed. A window that
  cannot ask stays while it holds a field, and closes when it has nothing to lose. Only the shade
  hears the press, so nothing drawn outside the box closes the window.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.PressOutside
  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.CoreComponents
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaCmsCoreWeb.Live.Admin.Components.{DetailModal, SkipQuestion}

  @field ~s(<input name="name">)

  defp modal(body, request \\ nil) do
    assigns = %{body: Phoenix.HTML.raw(body), request: request}

    rendered_to_string(~H"""
    <CoreComponents.modal id="box" request_close={@request}>{@body}</CoreComponents.modal>
    """)
  end

  defp detail(body, request \\ nil) do
    assigns = %{body: Phoenix.HTML.raw(body), request: request}

    rendered_to_string(~H"""
    <DetailModal.shell
      id="box"
      icon="hero-map-pin"
      title="A site"
      active_tab="one"
      tab_event="tab"
      close_event="close_box"
      request_close={@request}
    >
      {@body}
    </DetailModal.shell>
    """)
  end

  defp pressed(html), do: press_outside(html, "#box-backdrop")

  defp binding(html, selector, attribute) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(attribute)
  end

  for {name, field} <- [
        input: ~s(<form phx-change="validate"><input name="name"></form>),
        textarea: ~s(<textarea name="note"></textarea>),
        select: ~s(<form><select name="kind"></select></form>),
        editor: ~s(<div contenteditable="true"></div>)
      ] do
    test "a modal and a details window that cannot ask stay with a field (#{name})" do
      assert pressed(modal(unquote(field))) == []
      assert pressed(detail(unquote(field))) == []
    end
  end

  test "one that only shows something, or asks yes or no, closes" do
    hidden = ~s(<form phx-submit="yes"><input type="hidden" name="id"></form>)

    for body <- [~s(<p>Archived</p><button phx-click="yes">Yes</button>), hidden, ""] do
      assert pressed(modal(body)) != []
      assert "push" in pressed(detail(body))
    end
  end

  test "a table's filter and page size are not a field to lose" do
    table =
      ~s(<form phx-change="filter"><input name="q"></form>) <>
        ~s(<form phx-change="change_page_size"><select name="size"></select></form>)

    assert pressed(modal(table)) != []
    assert pressed(detail(table)) != []
    assert pressed(modal(table <> "<textarea></textarea>")) == []
  end

  test "a window with a field and no button that closes it closes by the press" do
    box = fn button ->
      assigns = %{
        away: CoreComponents.close_outside("#box", "data-close"),
        close: Phoenix.LiveView.JS.push("close"),
        button: Phoenix.HTML.raw(button)
      }

      rendered_to_string(~H"""
      <div id="box" data-close={@close} phx-click={@away}><input name="name" />{@button}</div>
      """)
    end

    assert press_outside(box.(""), "#box") == ["push"]
    assert press_outside(box.(~s(<button phx-click="data-close">X</button>)), "#box") == []
  end

  test "Escape and the X close one with a field" do
    for html <- [modal(@field), detail(@field)] do
      assert [_js] = binding(html, "[phx-key=escape]", "phx-window-keydown")
      assert [_js] = binding(html, "button[aria-label=close]", "phx-click")
    end
  end

  test "in one the page closes, a press on the shade sends what its X sends, field or not" do
    request = Windows.ask_close("box", :modal)

    for body <- [@field, "<p>Archived</p>"],
        html <- [modal(body, request), detail(body, request)] do
      assert [press] = binding(html, "#box-backdrop", "phx-click")
      assert binding(html, "button[aria-label=close]", "phx-click") == [press]
      assert ["push", %{"event" => "close_window"}] = press |> JSON.decode!() |> List.last()
    end
  end

  test "only the shade hears a press: a list, a picker or a question outside the box is not one" do
    for html <- [modal(@field), detail(@field)] do
      assert binding(html, "#box [phx-click-away]", "phx-click-away") == []

      assert html
             |> LazyHTML.from_document()
             |> LazyHTML.query("#box-backdrop > *")
             |> Enum.empty?()

      assert html
             |> LazyHTML.from_document()
             |> LazyHTML.query("#box-backdrop #box-container")
             |> Enum.empty?()
    end
  end

  test "a window whose X loses nothing closes by the press although it has a field" do
    html = modal(@field, CoreComponents.hide_modal("box"))

    assert [press] = binding(html, "#box-backdrop", "phx-click")
    assert binding(html, "button[aria-label=close]", "phx-click") == [press]
    assert "hide" in pressed(html)
  end

  test "a question with a reason hears a press on its shade as its Cancel" do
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

    html = render_component(&Ask.window/1, question: question)

    assert binding(html, "#admin-question-backdrop", "phx-click") == ["question_cancel"]
  end

  test "a skip question is cancelled by a press on its shade only while no reason is typed" do
    html =
      render_component(&SkipQuestion.window/1,
        id: "skip",
        title: "Skip?",
        on_confirm: "skip",
        on_cancel: "skip_cancel"
      )

    assert [press] = binding(html, "#skip-backdrop", "phx-click")

    assert [["exec", %{"attr" => "data-cancel", "to" => "#skip:has(input:placeholder-shown)"}]] =
             JSON.decode!(press)

    assert [cancel] = binding(html, "#skip", "data-cancel")
    assert [["push", %{"event" => "skip_cancel"}]] = JSON.decode!(cancel)
  end
end
