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

  test "a needed reason left empty is tied to its sentence, for a screen reader" do
    question = %{
      title: "Pause?",
      body: nil,
      tone: :warn,
      typed: "",
      error: nil,
      confirm_label: "Pause it",
      cancel_label: nil,
      reason: %{label: "Why", placeholder: nil, required: true}
    }

    refute described_by(question)

    refused = %{question | error: "Please say why, in a few words."}
    said = refused |> drawn() |> LazyHTML.query_by_id(described_by(refused)) |> LazyHTML.text()

    assert String.trim(said) == "Please say why, in a few words."
  end

  defp drawn(question),
    do: (&Ask.window/1) |> render_component(question: question) |> LazyHTML.from_fragment()

  defp described_by(question) do
    question
    |> drawn()
    |> LazyHTML.query("textarea[name=reason]")
    |> LazyHTML.attribute("aria-describedby")
    |> List.first()
  end
end
