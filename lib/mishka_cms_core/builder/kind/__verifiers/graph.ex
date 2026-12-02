# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Graph do
  @moduledoc """
  A `:graph` kind's zoom range runs from `min` up to `max`, its ports sit on at least one side,
  and a `router` or `layout` it names is a module that answers the builder's callbacks: `routes/2`
  and `route/3` for a router, `tidy/2`, `land/3` and `settle/3` for a layout.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @needs %{router: [routes: 2, route: 3], layout: [tidy: 2, land: 3, settle: 3]}

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)

    with :ok <- zoom(module, Verifier.get_option(dsl, [:graph], :zoom, [])),
         :ok <- ports(module, Verifier.get_option(dsl, [:graph], :ports, [])),
         :ok <- answers(module, :router, Verifier.get_option(dsl, [:graph], :router)) do
      answers(module, :layout, Verifier.get_option(dsl, [:graph], :layout))
    end
  end

  defp zoom(module, zoom) do
    case Keyword.get(zoom, :min, 60) <= Keyword.get(zoom, :max, 130) do
      true ->
        :ok

      false ->
        error(module, :zoom, "the zoom's min #{zoom[:min]} is larger than its max #{zoom[:max]}")
    end
  end

  defp ports(module, ports) do
    case Keyword.get(ports, :sides, [:left]) do
      [] -> error(module, :ports, "the ports need at least one side")
      _sides -> :ok
    end
  end

  defp answers(_module, _option, nil), do: :ok

  defp answers(module, option, named) do
    needed = Map.fetch!(@needs, option)

    missing =
      case Code.ensure_compiled(named) do
        {:module, ^named} ->
          Enum.reject(needed, fn {name, arity} -> function_exported?(named, name, arity) end)

        {:error, _reason} ->
          :not_loaded
      end

    case missing do
      [] ->
        :ok

      :not_loaded ->
        error(module, option, "the #{option} module #{inspect(named)} does not exist")

      missing ->
        names = Enum.map_join(missing, ", ", fn {name, arity} -> "#{name}/#{arity}" end)
        error(module, option, "the #{option} module #{inspect(named)} does not export #{names}")
    end
  end

  defp error(module, option, message),
    do: {:error, DslError.exception(module: module, path: [:graph, option], message: message)}
end
