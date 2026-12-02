# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PagePartsCase do
  @moduledoc """
  The contract of a plugin on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) as
  one `use` line in its extension's suite:

      defmodule MyExtension.WorkflowPartsTest do
        use MishkaCmsCore.Test.PagePartsCase,
          plugin: MyExtension.WorkflowParts,
          page: "automation.workflow",
          kind: :tab
      end

  The plugin is registered on the event for each test, as an extension registers it, and the page
  asks for the slot as a full admin, as an admin who holds nothing, and as nobody. It proves that:

    * the plugin's parts are listed, each a whole part (drawn: its component or render function
      exists; counted: its `count` takes a record; handled: its `handle` takes a socket and params);
    * a part that names `permissions` is not listed for an admin who holds none of them, and no
      part is listed for nobody;
    * every key of an extension's part starts with a name and a dot, unless `own: true` says the
      plugin is the page's own.

  `context:` adds to what the page is handed (`%{site_id: ...}`); `record:` is what `count` is
  called with (`nil`). The event is global, so the tests are not async.
  """

  use ExUnit.CaseTemplate

  using opts do
    quote do
      use ExUnit.Case, async: false

      @page_parts_opts unquote(opts)

      setup do
        MishkaCmsCore.Test.PagePartsCase.register!(@page_parts_opts)
      end

      test "the plugin's parts are listed, drawn, counted and handled" do
        MishkaCmsCore.Test.PagePartsCase.listed!(@page_parts_opts)
      end

      test "a part is gated by its permissions" do
        MishkaCmsCore.Test.PagePartsCase.gated!(@page_parts_opts)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @full %{site_id: nil, permissions: [%{name: "*"}]}
  @empty %{site_id: nil, permissions: []}
  @key ~r/^[a-z][a-z0-9_]*\.[a-z0-9_.\-]+$/

  @doc false
  def register!(opts) do
    MishkaCmsCore.Test.Installer.register!(Keyword.fetch!(opts, :plugin), PageParts.event())
    :ok
  end

  @doc false
  def listed!(opts) do
    parts = ask(opts, @full)
    mine = mine(parts, opts)

    assert mine != [], "#{inspect(opts[:plugin])} added no part to #{opts[:page]} #{opts[:kind]}"

    for part <- mine do
      drawn!(part)
      counted!(part, opts)
      handled!(part)
      named!(part, opts)
    end
  end

  @doc false
  def gated!(opts) do
    full = opts |> ask(@full) |> mine(opts)
    bare = opts |> ask(@empty) |> mine(opts) |> Enum.map(& &1.key)

    for %{permissions: [_ | _], key: key} <- full do
      refute key in bare, "#{key} is listed for an admin who holds none of its permissions"
    end

    assert ask(opts, nil) == [], "a part is listed for nobody"
  end

  defp ask(opts, actor) do
    context = opts |> Keyword.get(:context, %{}) |> Map.put(:actor, actor)
    PageParts.all(Keyword.fetch!(opts, :page), Keyword.fetch!(opts, :kind), context)
  end

  defp mine(parts, opts) do
    keys = handed_keys(opts)
    Enum.filter(parts, &(&1.key in keys))
  end

  defp handed_keys(opts) do
    seed = %{
      page: Keyword.fetch!(opts, :page),
      kind: Keyword.fetch!(opts, :kind),
      context: opts |> Keyword.get(:context, %{}) |> Map.put(:actor, @full),
      parts: []
    }

    case Keyword.fetch!(opts, :plugin).call(seed) do
      {:reply, %{parts: parts}} when is_list(parts) -> Enum.map(parts, &Map.get(&1, :key))
      _other -> []
    end
  end

  defp drawn!(%{component: nil, render: nil}), do: :ok

  defp drawn!(%{component: component, render: nil}) do
    assert Code.ensure_loaded?(component), "#{inspect(component)} is not a module"
    assert function_exported?(component, :render, 1), "#{inspect(component)} draws nothing"
  end

  defp drawn!(%{render: {module, function}}) do
    assert Code.ensure_loaded?(module) and function_exported?(module, function, 1),
           "#{inspect(module)}.#{function}/1 does not exist"
  end

  defp counted!(%{count: nil}, _opts), do: :ok

  defp counted!(%{count: {module, function}} = part, opts) do
    assert Code.ensure_loaded?(module) and function_exported?(module, function, 1),
           "#{inspect(module)}.#{function}/1 does not exist"

    count = PageParts.count(part, Keyword.get(opts, :record))
    assert count?(count), "#{part.key} counted #{inspect(count)}"
  end

  defp count?(nil), do: true
  defp count?(count), do: is_integer(count) and count >= 0

  defp handled!(%{handle: nil}), do: :ok

  defp handled!(%{handle: {module, function}}) do
    assert Code.ensure_loaded?(module) and function_exported?(module, function, 2),
           "#{inspect(module)}.#{function}/2 does not exist"
  end

  defp named!(part, opts) do
    case Keyword.get(opts, :own, false) do
      true ->
        :ok

      false ->
        assert Regex.match?(@key, part.key), "#{part.key} does not start with its name and a dot"
    end
  end
end
