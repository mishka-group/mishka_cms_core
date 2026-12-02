# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Picked do
  @moduledoc """
  The rows a gervaz table's bulk action runs on, read as records, for a page that asks about them
  before it acts: how many can run, which are skipped, their names.

  A bulk action with `handler fn selected, state -> … end` is given the table's selection as gervaz
  keeps it, a list of ids, `:all` (every row that matches) or `{:all_except, ids}`. `records/3`
  reads exactly those rows through the table's own read (its filters, search, tenant and
  actor), the way gervaz's own bulk update reaches them
  (`MishkaGervaz.Table.Web.Events.BulkActionHandler.build_bulk_query/3`):

      action :pause, type: :event, handler: fn selected, state ->
        {:ok, workflows} = Picked.records(selected, state, select: [:id, :name, :state])
        send(self(), {:picked, :pause, workflows})
        :ok
      end

  `opts`: `select:` the fields to read, `load:` what to load with them.
  """

  alias MishkaGervaz.Table.Web.Events

  @typedoc "A gervaz table's selection."
  @type selected :: [term()] | :all | {:all_except, [term()]}

  @doc "Reads the rows `selected` names in the table of `state` (see the moduledoc)."
  @spec records(selected(), map(), keyword()) :: {:ok, [struct()]} | {:error, term()}
  def records(selected, state, opts \\ []) do
    handler = Events.bulk_action_handler(state)

    state.static.resource
    |> handler.build_bulk_query(state, except(selected))
    |> only(selected)
    |> select(opts[:select])
    |> Ash.Query.load(opts[:load] || [])
    |> Ash.read(read_opts(state))
  end

  defp read_opts(%{master_user?: true, current_user: user}), do: [actor: user]
  defp read_opts(%{current_user: user}), do: [actor: user, tenant: user.site_id]

  defp except({:all_except, ids}), do: {:exclude, ids}
  defp except(_selected), do: nil

  defp only(query, ids) when is_list(ids), do: Ash.Query.filter_input(query, %{id: %{in: ids}})
  defp only(query, _all), do: query

  defp select(query, nil), do: query
  defp select(query, fields), do: Ash.Query.select(query, fields)
end
