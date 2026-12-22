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

  test "a line between two steps has one colour, from both steps" do
    steps = [
      %{id: "read", name: "Read", state: :done},
      %{id: "check", name: "Check", state: :skipped},
      %{id: "wait", name: "Wait", state: :skipped},
      %{id: "a", name: "A", state: :wait},
      %{id: "b", name: "B", state: :wait},
      %{id: "go", name: "Go", state: :done},
      %{id: "now", name: "Now", state: :run},
      %{id: "next", name: "Next", state: :todo}
    ]

    assigns = %{steps: steps}

    doc =
      LazyHTML.from_fragment(
        rendered_to_string(~H"""
        <Stepper.lane steps={@steps} testid="lane" />
        """)
      )

    halves =
      for step <- steps do
        doc
        |> LazyHTML.query(~s([data-testid="lane-step-#{step.id}"] span[data-line]))
        |> Enum.map(&(&1 |> LazyHTML.attribute("data-line") |> List.first()))
      end

    lines =
      halves
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] ->
        assert List.last(from) == List.first(to)
        List.last(from)
      end)

    assert lines == ~w(done off off off off run off)
  end

  test "a done step whose pill warns has an amber stop; one rejected or approved keeps its green" do
    pills = %{warn: "Ended: no tools", bad: "Rejected", ok: "Approved"}

    steps =
      for {tone, label} <- pills,
          do: %{id: tone, name: label, state: :done, pill: %{label: label, tone: tone}}

    assigns = %{steps: [%{id: "ask", name: "Ask", state: :wait} | steps]}

    doc =
      LazyHTML.from_fragment(
        rendered_to_string(~H"""
        <Stepper.lane steps={@steps} testid="lane" />
        """)
      )

    classes = fn id ->
      [class] =
        doc |> LazyHTML.query(~s([data-testid="lane-pick-#{id}"])) |> LazyHTML.attribute("class")

      String.split(class)
    end

    assert "bg-[#e0a23a]" in classes.(:warn) and "border-[#e0a23a]" in classes.(:warn)
    refute "bg-[#1f9d6b]" in classes.(:warn)
    for tone <- [:ok, :bad], do: assert("bg-[#1f9d6b]" in classes.(tone))
    refute "bg-[#e0a23a]" in classes.("ask")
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

  test "a long name wraps under its own stop, and the lane scrolls instead of letting columns overlap" do
    long = "Each comment: check each item against the site's rules before it is published"
    steps = [%{id: "each", name: long, state: :done} | @steps]
    assigns = %{steps: steps}

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} orientation={:horizontal} testid="lane" />
      """)

    doc = LazyHTML.from_fragment(html)
    lane = LazyHTML.query(doc, ~s([data-testid="lane"]))
    assert classes(lane) |> MapSet.member?("overflow-x-auto")

    name = LazyHTML.query(doc, ~s([data-testid="lane-name-each"]))
    assert LazyHTML.text(name) =~ long
    assert LazyHTML.attribute(name, "title") == [long]
    name_classes = classes(name)
    assert MapSet.member?(name_classes, "line-clamp-2")
    refute MapSet.member?(name_classes, "truncate")
    refute MapSet.member?(name_classes, "whitespace-nowrap")

    for step <- steps do
      column = LazyHTML.query(doc, ~s([data-testid="lane-step-#{step.id}"]))
      refute column |> classes() |> MapSet.member?("min-w-0")

      text = LazyHTML.query(column, "div.w-full.min-w-28")
      assert Enum.count(text) == 1

      assert text |> LazyHTML.query(~s([data-testid="lane-name-#{step.id}"])) |> Enum.count() ==
               1
    end
  end

  test "the open step has one indigo halo centred on its stop, in every state" do
    for state <- [:done, :fail, :wait, :run, :kept, :todo] do
      assigns = %{steps: [%{id: "one", name: "One", state: state}]}

      html =
        rendered_to_string(~H"""
        <Stepper.lane steps={@steps} selected="one" testid="lane" />
        """)

      stop = html |> LazyHTML.from_fragment() |> LazyHTML.query(~s([data-testid="lane-pick-one"]))
      stop_classes = classes(stop)

      assert LazyHTML.attribute(stop, "data-halo") == ["current"]
      assert MapSet.member?(stop_classes, "shadow-[0_0_0_4px_rgba(109,105,230,0.26)]")
      assert MapSet.member?(stop_classes, "border-[#5b57d6]")
      assert Enum.count(stop_classes, &String.starts_with?(&1, "border-[#")) == 1
      assert Enum.count(stop_classes, &String.starts_with?(&1, "shadow-")) == 1
      refute Enum.any?(stop_classes, &String.starts_with?(&1, "ring"))
    end

    assigns = %{steps: @steps}

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} selected="fetch" testid="lane" />
      """)

    doc = LazyHTML.from_fragment(html)
    ask = LazyHTML.query(doc, ~s([data-testid="lane-pick-ask"]))
    assert LazyHTML.attribute(ask, "data-halo") == ["wait"]
    assert ask |> classes() |> Enum.count(&String.starts_with?(&1, "shadow-")) == 1

    assert doc
           |> LazyHTML.query(~s([data-testid="lane-pick-send"]))
           |> LazyHTML.attribute("data-halo") == []
  end

  test "a stop draws its kind's icon in every state, and keeps the state's icon without one" do
    plain_path = fn html, id ->
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s([data-testid="lane-pick-#{id}"] path))
      |> LazyHTML.attribute("d")
    end

    for icon <- Stepper.icons(), state <- Stepper.states() do
      assigns = %{
        steps: [
          %{id: "a", name: "A", state: state, icon: icon},
          %{id: "b", name: "B", state: state}
        ]
      }

      html =
        rendered_to_string(~H"""
        <Stepper.lane steps={@steps} testid="lane" />
        """)

      doc = LazyHTML.from_fragment(html)
      stop = LazyHTML.query(doc, ~s([data-testid="lane-pick-a"]))

      assert LazyHTML.attribute(stop, "data-icon") == [icon]
      assert plain_path.(html, "a") != plain_path.(html, "b")

      assert doc
             |> LazyHTML.query(~s([data-testid="lane-pick-b"]))
             |> LazyHTML.attribute("data-icon") == []
    end

    paths =
      for icon <- Stepper.icons() do
        assigns = %{steps: [%{id: "a", name: "A", state: :done, icon: icon}]}

        ~H"""
        <Stepper.lane steps={@steps} testid="lane" />
        """
        |> rendered_to_string()
        |> plain_path.("a")
      end

    assert paths |> MapSet.new() |> MapSet.size() == length(Stepper.icons())

    assigns = %{
      steps: [
        %{id: "a", name: "A", state: :done, icon: "nope"},
        %{id: "b", name: "B", state: :done}
      ]
    }

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} testid="lane" />
      """)

    assert plain_path.(html, "a") == plain_path.(html, "b")

    assert html
           |> LazyHTML.from_fragment()
           |> LazyHTML.query(~s([data-testid="lane-pick-a"]))
           |> LazyHTML.attribute("data-icon") == []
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
    assert LazyHTML.attribute(pill, "data-tone") == ["bad"]
  end

  test "a step's own pill says its words in its tone in place of its state's, the stop keeps its state" do
    steps = [
      %{id: "yes", name: "Yes", state: :done, pill: %{label: "Approved", tone: :ok}},
      %{id: "no", name: "No", state: :done, pill: %{label: "Rejected", tone: :bad}},
      %{id: "plain", name: "Plain", state: :done}
    ]

    assigns = %{steps: steps}

    html =
      rendered_to_string(~H"""
      <Stepper.lane steps={@steps} testid="lane" />
      <Stepper.pill state={:done} pill={%{label: "Ended", tone: :mute}} testid="record-state" />
      """)

    doc = LazyHTML.from_fragment(html)
    no = LazyHTML.query(doc, ~s([data-testid="lane-step-no"]))
    assert LazyHTML.attribute(no, "data-state") == ["done"]
    assert no |> LazyHTML.text() =~ "Rejected"
    refute no |> LazyHTML.text() =~ "Done"
    assert no |> LazyHTML.query(~s([data-tone="bad"])) |> Enum.count() == 1

    assert doc |> LazyHTML.query(~s([data-testid="lane-step-yes"])) |> LazyHTML.text() =~
             "Approved"

    assert doc |> LazyHTML.query(~s([data-testid="lane-step-plain"])) |> LazyHTML.text() =~
             "Done"

    record = LazyHTML.query(doc, ~s([data-testid="record-state"]))
    assert LazyHTML.text(record) =~ "Ended"
    assert LazyHTML.attribute(record, "data-state") == ["done"]
    assert LazyHTML.attribute(record, "data-tone") == ["mute"]
  end

  defp classes(node) do
    node
    |> LazyHTML.attribute("class")
    |> Enum.flat_map(&String.split/1)
    |> MapSet.new()
  end
end
