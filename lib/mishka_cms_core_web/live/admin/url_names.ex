# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.UrlNames do
  @moduledoc """
  The address of an admin page whose gervaz table is driven by short names of the page's own
  (`?q=lamp&project=…&view=board&page=2&per=50`), not gervaz's (`?t_filter_q=…&t_template=…`).
  The page owns its address: its controls patch it, and the table reads it through `decode/4` and
  its `url_state`. The table keeps `url_sync` in `:read_only` mode, so it never writes the address
  itself.

      @names [
        prefix: "wf",
        filters: [:q, :project, :state],
        template: {"view", %{"lanes" => :workflow_lanes, "board" => :workflow_board}},
        page: "page",
        page_size: "per",
        defaults: %{"scope" => "active"}
      ]

      def handle_params(params, uri, socket) do
        {:noreply, assign(socket, :url_state, UrlNames.decode(params, uri, MyApp.Workflow, @names))}
      end

  Names:

    * `:prefix` - the table's own `url_sync` prefix
    * `:filters` - the table's filters, each read from the parameter of the same name
    * `:template` - `{param, %{word => template name}}`: the parameter that picks the template
    * `:page`, `:page_size` - the parameters of the page and its size
    * `:others` - any other parameter of the table's `url_sync`, by the name gervaz gives it after the
      prefix, each `{param, %{word => value}}` as `:template` is: `[sort: {"order", %{"newest" =>
      "inserted_at:desc"}}]` reads `?order=newest` as `?wf_sort=inserted_at:desc`. A word that is not
      named reads as missing
    * `:defaults` - a value a parameter takes when the address leaves it out

  `query/1` writes a map of such parameters back as an address's query, without the empty ones.
  """

  alias MishkaGervaz.Table.Web.UrlSync

  @doc """
  The gervaz `url_state` of the page's address `uri` and its `params`, read with `names` for the
  table of `resource` (see the moduledoc).
  """
  @spec decode(map(), String.t(), module(), keyword()) :: map() | nil
  def decode(params, uri, resource, names) do
    params = Map.merge(Keyword.get(names, :defaults, %{}), drop_empty(params))
    prefix = Keyword.fetch!(names, :prefix)

    params
    |> filters(prefix, Keyword.get(names, :filters, []))
    |> put(prefix <> "_template", value(params, Keyword.get(names, :template)))
    |> put(prefix <> "_page", Map.get(params, Keyword.get(names, :page, "page")))
    |> put(prefix <> "_page_size", Map.get(params, Keyword.get(names, :page_size, "per")))
    |> others(params, prefix, Keyword.get(names, :others, []))
    |> UrlSync.decode(uri, resource)
  end

  @doc "The query of an address from `params`, its empty values left out, in a stable order."
  @spec query(map()) :: String.t()
  def query(params) do
    params
    |> drop_empty()
    |> Enum.sort()
    |> URI.encode_query()
  end

  defp filters(params, prefix, names) do
    for name <- names,
        value = Map.get(params, to_string(name)),
        is_binary(value),
        into: %{},
        do: {"#{prefix}_filter_#{name}", value}
  end

  defp others(own, params, prefix, names) do
    for {name, words} <- names,
        reduce: own,
        do: (own -> put(own, "#{prefix}_#{name}", value(params, words)))
  end

  defp value(_params, nil), do: nil

  defp value(params, {param, words}) do
    case Map.fetch(words, Map.get(params, param)) do
      {:ok, name} -> to_string(name)
      :error -> nil
    end
  end

  defp put(params, _key, nil), do: params
  defp put(params, key, value), do: Map.put(params, key, value)

  defp drop_empty(params),
    do: Map.reject(params, fn {_key, value} -> value in [nil, ""] or not is_binary(value) end)
end
