# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.AskTest do
  @moduledoc "The question window an admin page asks with, its reason box included."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Live.Admin.Ask

  test "a question that asks why names its Cancel button when the page does not" do
    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}}}

    %{assigns: %{question: question}} =
      Ask.ask(
        socket,
        [title: "Pause?", confirm_label: "Pause it", reason: [label: "Why"]],
        nil,
        "do_pause"
      )

    html = render_component(&Ask.window/1, question: question)

    [cancel] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("button[phx-click=question_cancel]")
      |> Enum.map(&String.trim(LazyHTML.text(&1)))

    assert cancel =~ "Cancel"
  end
end
