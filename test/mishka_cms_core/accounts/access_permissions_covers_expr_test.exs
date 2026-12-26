# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.AccessPermissionsCoversExprTest do
  @moduledoc """
  `AccessPermissions.covers_expr/2`, held to `covers?/2` on names of odd segments: what a regular
  expression gives a meaning, empty segments and wildcards in every place.
  """
  use MishkaCmsCore.DataCase, async: true
  use ExUnitProperties

  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Site

  require Ash.Query

  @segments ~w(a b * a* *a x.y % _ \( \) ? \\ [a] $ ^ + {1} |) ++ ["", "a b"]

  setup do
    %{site: create_site!()}
  end

  property "the database answers as covers?/2 does", %{site: site} do
    check all(
            pairs <- StreamData.list_of(StreamData.tuple({name(), name()}), length: 10),
            max_runs: 1_000
          ) do
      for {{held, required}, covers?} <- Enum.zip(pairs, in_sql(pairs, site)) do
        assert covers? == AccessPermissions.covers?(held, required),
               "#{inspect(held)} covers #{inspect(required)}"
      end
    end
  end

  test "a wildcard covers one segment in the middle and the rest at the end", %{site: site} do
    pairs = [
      {"*", "admin:dashboard:blog:post"},
      {"admin:*", "admin:dashboard:blog:*"},
      {"admin:dashboard:*", "admin:api:blog:post"},
      {"x:*:z", "x:a:z"},
      {"x:*:z", "x:a:b:z"},
      {"a*", "ab"},
      {"admin:*", "admin"},
      {"a_b:c", "axb:c"}
    ]

    assert in_sql(pairs, site) == [true, true, false, true, false, false, false, false]
  end

  defp in_sql(pairs, site) do
    indexed = Enum.with_index(pairs)

    row =
      indexed
      |> Enum.reduce(Ash.Query.filter(Site, id == ^site.id), fn {{held, required}, i}, query ->
        Ash.Query.calculate(
          query,
          :"c#{i}",
          :boolean,
          AccessPermissions.covers_expr(held, required)
        )
      end)
      |> Ash.read_one!(authorize?: false)

    for {_pair, i} <- indexed, do: row.calculations[:"c#{i}"]
  end

  defp name do
    @segments
    |> StreamData.member_of()
    |> StreamData.list_of(min_length: 1, max_length: 6)
    |> StreamData.map(&Enum.join(&1, ":"))
  end
end
