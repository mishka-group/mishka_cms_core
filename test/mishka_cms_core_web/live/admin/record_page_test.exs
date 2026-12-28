# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.RecordPageTest do
  @moduledoc """
  The frame of a record page reads its tab from the address, falls back to the first tab for an
  unknown one, writes another tab's address keeping the page's own params, and draws the block of
  a record that is not here with its way back.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Live.Admin.PageParts.Part
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  defmodule Counts do
    @moduledoc false
    def runs(%{runs: runs}), do: runs
  end

  @parts [
    %Part{key: "overview", label: "Overview", order: 10},
    %Part{key: "runs", label: "Runs", order: 20, count: {Counts, :runs}},
    %Part{key: "settings", label: "Settings", order: 30}
  ]

  test "the tab comes from ?tab=, and an unknown or missing one opens the first" do
    assert %{key: "runs"} = RecordPage.tab(@parts, %{"tab" => "runs"})
    assert %{key: "overview"} = RecordPage.tab(@parts, %{"tab" => "nope"})
    assert %{key: "overview"} = RecordPage.tab(@parts, %{})
    assert RecordPage.tab([], %{"tab" => "runs"}) == nil
  end

  test "another tab's address keeps the page's own params and drops the empty ones" do
    path =
      RecordPage.tab_path("/admin/w/1", %{"tab" => "runs", "q" => "late", "x" => ""}, "settings")

    assert %URI{path: "/admin/w/1", query: query} = URI.parse(path)
    assert URI.decode_query(query) == %{"tab" => "settings", "q" => "late"}
  end

  test "the frame draws the trail, the tabs with their counts and the chosen tab" do
    tabs = RecordPage.tab_links(@parts, %{runs: 12}, "/admin/w/1", %{})
    assigns = %{tabs: tabs}

    html =
      rendered_to_string(~H"""
      <RecordPage.frame
        title="Weekly report"
        trail={[%{label: "Automation", navigate: "/admin/a"}, %{label: "Workflows"}]}
        tabs={@tabs}
        tab="runs"
      >
        <:menu><button>Duplicate</button></:menu>
        <p id="body">The tab's body</p>
      </RecordPage.frame>
      """)

    doc = LazyHTML.from_fragment(html)

    assert text(doc, "h1") == "Weekly report"
    assert text(doc, "[data-testid=page-trail] a") == "Automation"
    assert text(doc, "[data-testid=record-tabs-runs-count]") == "12"
    assert attribute(doc, "[data-testid=record-tabs-runs]", "aria-selected") == "true"
    assert attribute(doc, "[data-testid=record-tabs-overview]", "aria-selected") == "false"
    assert attribute(doc, "[data-testid=record-tabs-settings]", "href") =~ "tab=settings"
    assert text(doc, "[data-testid=record-more-menu] button") == "Duplicate"
    assert text(doc, "#body") == "The tab's body"
  end

  test "a tab's count of a thousand or more is written in the reader's language" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <RecordPage.tabs tabs={[%{key: "calls", label: "Calls", count: 1229, patch: "?"}]} tab="calls" />
      """)

    assert html |> LazyHTML.from_fragment() |> text("[data-testid=record-tabs-calls-count]") ==
             "1,229"
  end

  test "a record that is not here says so and links back to its list" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <RecordPage.not_here
        title="This workflow is not here"
        text="It may have been deleted."
        back="Back to Workflows"
        navigate="/admin/workflows"
      />
      """)

    doc = LazyHTML.from_fragment(html)

    assert text(doc, "[data-testid=not-here] h2") == "This workflow is not here"
    assert attribute(doc, "[data-testid=not-here-back]", "href") == "/admin/workflows"
  end

  test "the tab row draws its line inside its box, so it never scrolls up and down" do
    tabs = RecordPage.tab_links(@parts, %{runs: 12}, "/admin/w/1", %{})
    assigns = %{tabs: tabs}

    html =
      rendered_to_string(~H"""
      <RecordPage.tabs tabs={@tabs} tab="runs" />
      """)

    doc = LazyHTML.from_fragment(html)
    row = classes(doc, "[data-testid=record-tabs]")

    assert MapSet.member?(row, "shadow-[inset_0_-1px_0_#ecebe6]")
    refute MapSet.member?(row, "border-b")

    for key <- ["overview", "runs", "settings"] do
      refute doc |> classes("[data-testid=record-tabs-#{key}]") |> MapSet.member?("-mb-px")
    end
  end

  test "on a phone the head's buttons fill their lines, the More actions menu keeping its size" do
    assigns = %{}

    doc =
      rendered_to_string(~H"""
      <RecordPage.frame title="Read only" testid="mcp">
        <:actions><button>Copy the address</button><button>New key</button></:actions>
        <:menu><button>Archive</button></:menu>
      </RecordPage.frame>
      """)
      |> LazyHTML.from_fragment()

    row = classes(doc, "[data-testid=page-actions]")

    assert MapSet.member?(row, "justify-end")
    assert MapSet.member?(row, "max-[640px]:w-full")
    assert MapSet.member?(row, "max-[640px]:[&>*]:flex-auto")
    assert MapSet.member?(row, "max-[640px]:[&>:has(>[data-testid=record-more])]:flex-none")

    assert doc
           |> LazyHTML.query("[data-testid=page-actions] > * > [data-testid=record-more]")
           |> Enum.count() == 1
  end

  test "the More actions menu keeps its words by default, and an icon-only one names itself" do
    assigns = %{}

    words =
      rendered_to_string(~H"""
      <RecordPage.more id="w-more"><button>Duplicate</button></RecordPage.more>
      """)
      |> LazyHTML.from_fragment()

    assert text(words, "[data-testid=record-more]") =~ "More actions"
    assert attribute(words, "[data-testid=record-more]", "aria-label") == nil
    assert words |> LazyHTML.query("[data-testid=record-more] svg") |> Enum.count() == 0

    icon =
      rendered_to_string(~H"""
      <RecordPage.more id="w-more" icon_only><button>Duplicate</button></RecordPage.more>
      """)
      |> LazyHTML.from_fragment()

    assert text(icon, "[data-testid=record-more]") == ""
    assert attribute(icon, "[data-testid=record-more]", "aria-label") == "More actions"
    assert attribute(icon, "[data-testid=record-more]", "title") == "More actions"
    assert attribute(icon, "[data-testid=record-more]", "aria-controls") == "w-more-menu"
    assert icon |> LazyHTML.query("[data-testid=record-more] svg") |> Enum.count() == 1
    assert text(icon, "[data-testid=record-more-menu] button") == "Duplicate"

    named =
      rendered_to_string(~H"""
      <RecordPage.more id="w-more" label="Workflow actions" icon_only>
        <button>A</button>
      </RecordPage.more>
      """)
      |> LazyHTML.from_fragment()

    assert attribute(named, "[data-testid=record-more]", "aria-label") == "Workflow actions"
  end

  test "the More actions menu opens where it stays on the screen, with 44px items on a phone" do
    assigns = %{}

    doc =
      rendered_to_string(~H"""
      <RecordPage.more id="w-more"><button>Duplicate</button></RecordPage.more>
      """)
      |> LazyHTML.from_fragment()

    menu = classes(doc, "[data-testid=record-more-menu]")

    assert MapSet.member?(classes(doc, "#w-more"), "[anchor-scope:--record-more]")

    assert MapSet.member?(
             classes(doc, "[data-testid=record-more]"),
             "[anchor-name:--record-more]"
           )

    for class <-
          ~w(absolute right-0 max-[640px]:[&>*]:min-h-11
          supports-[anchor-scope:none]:fixed
          supports-[anchor-scope:none]:[position-anchor:--record-more]
          supports-[anchor-scope:none]:[position-try-fallbacks:flip-inline,flip-block,flip-block_flip-inline]),
        do: assert(MapSet.member?(menu, class))
  end

  defp classes(doc, selector) do
    doc
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute("class")
    |> Enum.flat_map(&String.split/1)
    |> MapSet.new()
  end

  defp text(doc, selector),
    do: doc |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp attribute(doc, selector, name),
    do: doc |> LazyHTML.query(selector) |> LazyHTML.attribute(name) |> List.first()
end
