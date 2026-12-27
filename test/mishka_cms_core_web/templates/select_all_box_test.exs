# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Templates.SelectAllBoxTest do
  @moduledoc """
  "Select all" over an empty list is shut in every card template of core, as there is no row to
  pick; it opens with the first row. The tables are found, not listed.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaGervaz.Resource.Info.Table
  alias MishkaGervaz.Table.Web.State

  @box "input.gervaz-select-all-checkbox"

  defp card_tables do
    {:ok, modules} = :application.get_key(:mishka_cms_core, :modules)

    for module <- modules,
        Spark.Dsl.is?(module, Ash.Resource),
        MishkaGervaz.Resource in Spark.extensions(module),
        Table.bulk_actions(module) != [],
        state = State.init("table", module, %{id: "u-1", site_id: nil, permissions: []}),
        template <- Enum.uniq([state.template | state.static.switchable_templates]),
        "MishkaCmsCoreWeb" == template |> Module.split() |> hd(),
        do: {template, state}
  end

  # The boxes the template draws over `total` rows, each with whether it is shut.
  defp boxes(template, state, total) do
    (&template.render/1)
    |> render_component(
      static: state.static,
      state: %{state | total_count: total, has_more?: false, loading: :loaded},
      stream: [],
      myself: nil,
      before_table: nil,
      empty?: total == 0,
      failed?: false
    )
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(@box)
    |> Enum.map(&(LazyHTML.attribute(&1, "disabled") != []))
  end

  test "is shut over no row, and open over one" do
    drawn =
      for {template, state} <- card_tables(), [_ | _] = open <- [boxes(template, state, 1)] do
        assert {template, Enum.any?(open)} == {template, false}
        assert {template, Enum.all?(boxes(template, state, 0))} == {template, true}
        template
      end

    assert length(Enum.uniq(drawn)) > 1
  end
end
