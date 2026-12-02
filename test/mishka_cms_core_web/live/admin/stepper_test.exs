# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.StepperTest do
  @moduledoc """
  The stepper draws one stop per step in its state, with the state's pill and the step's meta line,
  rings the chosen step, sends its event on a press only when it has one, and lays out in a row,
  a column, or a column that turns into a row from a small screen up.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Live.Admin.Stepper

  @steps [
    %{id: "fetch", name: "Fetch", state: :done, meta: "1.2s"},
    %{id: "old", name: "Old", state: :kept},
    %{id: "ask", name: "Ask", state: :wait, meta: "2h left"},
    %{id: "send", name: "Send", state: :todo}
  ]

  test "every state has its words and a tone, and an unknown one reads as not reached" do
    for state <- Stepper.states() do
      assert %{label: label, tone: tone} = Stepper.state(state)
      assert is_binary(label) and is_atom(tone)
    end

    assert length(Stepper.states()) == 8
    assert Stepper.state(:nope) == Stepper.state(:todo)
  end

  test "one stop per step, in its state, with its pill and meta line" do
    assigns = %{steps: @steps}

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} selected="ask" event="pick" testid="lane" />
      """)

    doc = LazyHTML.from_fragment(html)

    assert doc
           |> LazyHTML.query(~s([data-testid="lane-step-fetch"][data-state="done"]))
           |> Enum.count() == 1

    assert doc
           |> LazyHTML.query(~s([data-testid="lane-step-old"][data-state="kept"]))
           |> Enum.count() == 1

    assert doc |> LazyHTML.query(~s([data-testid="lane-meta-ask"])) |> LazyHTML.text() =~
             "2h left"

    assert doc |> LazyHTML.query(~s([data-testid="lane-meta-send"])) |> Enum.empty?()

    assert doc
           |> LazyHTML.query(~s([data-testid="lane-step-old"] [data-state="kept"]))
           |> LazyHTML.text() =~
             "Kept from before"

    ask = LazyHTML.query(doc, ~s([data-testid="lane-pick-ask"]))
    assert LazyHTML.attribute(ask, "aria-pressed") == ["true"]
    assert LazyHTML.attribute(ask, "phx-click") == ["pick"]
    assert LazyHTML.attribute(ask, "phx-value-step") == ["ask"]

    assert doc
           |> LazyHTML.query(~s([data-testid="lane-pick-fetch"]))
           |> LazyHTML.attribute("aria-pressed") == ["false"]
  end

  test "without an event the stops are not pressable, and the orientation sets the layout" do
    assigns = %{steps: @steps}

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} orientation={:vertical} />
      """)

    doc = LazyHTML.from_fragment(html)

    assert doc
           |> LazyHTML.query(~s([data-testid="stepper"][data-orientation="vertical"]))
           |> Enum.count() == 1

    assert doc |> LazyHTML.query(~s([data-testid="stepper-pick-fetch"][disabled])) |> Enum.count() ==
             1
  end

  test "a pill says a state's words, with its own testid" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <Stepper.pill state={:fail} testid="record-state" />
      """)

    pill = html |> LazyHTML.from_fragment() |> LazyHTML.query(~s([data-testid="record-state"]))
    assert LazyHTML.attribute(pill, "data-state") == ["fail"]
    assert LazyHTML.text(pill) =~ "Failed"
  end
end
