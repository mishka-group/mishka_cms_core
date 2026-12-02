# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Document do
  @moduledoc """
  A kind names a `document` module that implements `MishkaCmsCore.Builder.Kind.Document`: it
  exports `load/1`, `save/2`, `check/3` and `problems/2`, `code/2` when the kind offers the `:code`
  view, and `new_node/3` when the kind has a palette.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @required [load: 1, save: 2, check: 3, problems: 2]

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)

    case Verifier.get_option(dsl, [:editor], :document) do
      nil ->
        error(module, "an editor kind needs `editor do document MyDocument end`")

      document ->
        document
        |> missing(needed(dsl))
        |> answer(module, document)
    end
  end

  defp needed(dsl) do
    code = if :code in Verifier.get_option(dsl, [:editor], :views, []), do: [code: 2], else: []
    new_node = if Verifier.get_entities(dsl, [:palette]) == [], do: [], else: [new_node: 3]
    @required ++ code ++ new_node
  end

  defp missing(document, needed) do
    case Code.ensure_compiled(document) do
      {:module, ^document} ->
        Enum.reject(needed, fn {name, arity} -> function_exported?(document, name, arity) end)

      {:error, _reason} ->
        :not_loaded
    end
  end

  defp answer([], _module, _document), do: :ok

  defp answer(:not_loaded, module, document),
    do: error(module, "the document module #{inspect(document)} does not exist")

  defp answer(missing, module, document) do
    names = Enum.map_join(missing, ", ", fn {name, arity} -> "#{name}/#{arity}" end)

    error(
      module,
      "the document module #{inspect(document)} does not export #{names} of MishkaCmsCore.Builder.Kind.Document"
    )
  end

  defp error(module, message),
    do: {:error, DslError.exception(module: module, path: [:editor, :document], message: message)}
end
