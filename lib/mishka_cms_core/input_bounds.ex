# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.InputBounds do
  @moduledoc """
  The `validate(...)` ops GuardedStruct has no built-in for, which hold a free map or list that a
  person or an agent sends to a size a page can show and a row can store.

  A resource names this module as its `guardedstruct` block's `validate_derive`, then writes the
  ops in a field's `derives:` like any built-in one:

      guardedstruct do
        auto_wire true
        validate_derive MishkaCmsCore.InputBounds

        field :value, :map, derives: "validate(map, only_keys=[value], max_bytes=262144, max_depth=8)"
      end

    * `max_bytes=N` — the value takes at most `N` bytes in Erlang's external term format
      (`:erlang.external_size/1`), close to what its JSON column stores and cheap to count;
    * `max_depth=N` — maps and lists nest at most `N` deep, a scalar being depth 0;
    * `only_keys=[a, b]` — a map's keys, atoms or strings, are among the ones named, so a key the
      field does not know is refused rather than stored.

  Anything else is handed back to GuardedStruct, which reports it as an unknown op.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc """
  GuardedStruct's `validate_derive` callback: the input as it came when it holds the bound, or
  `{:error, field, op, message}`.
  """
  @spec validate(term(), term(), atom()) :: term() | {:error, atom(), atom(), String.t()}
  def validate({:max_bytes, limit}, input, field) when is_integer(limit) do
    case :erlang.external_size(input) <= limit do
      true -> input
      false -> {:error, field, :max_bytes, dgettext("errors", "This value is too large.")}
    end
  end

  def validate({:max_depth, limit}, input, field) when is_integer(limit) do
    case depth(input, limit + 1) <= limit do
      true -> input
      false -> {:error, field, :max_depth, dgettext("errors", "This value is nested too deep.")}
    end
  end

  def validate(%{only_keys: keys}, input, field) when is_map(input) do
    known = MapSet.new(keys, &to_string/1)

    input
    |> Map.keys()
    |> Enum.reject(&MapSet.member?(known, to_string(&1)))
    |> case do
      [] -> input
      _unknown -> {:error, field, :only_keys, dgettext("errors", "This value has unknown keys.")}
    end
  end

  def validate(%{only_keys: _keys}, input, _field), do: input

  defp depth(_input, 0), do: 0
  defp depth(%{__struct__: _} = _struct, _budget), do: 0

  defp depth(input, budget) when is_map(input),
    do: input |> Map.values() |> nested_depth(budget)

  defp depth(input, budget) when is_list(input), do: nested_depth(input, budget)
  defp depth(_scalar, _budget), do: 0

  defp nested_depth(values, budget),
    do: 1 + Enum.reduce(values, 0, &max(depth(&1, budget - 1), &2))
end
