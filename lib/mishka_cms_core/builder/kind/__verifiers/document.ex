# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Document do
  @moduledoc """
  A kind names a `document` module that implements `MishkaCmsCore.Builder.Kind.Document`: it
  exports `load/1`, `save/2`, `check/3` and `problems/2`, `code/2` when the kind offers the `:code`
  view, `from_code/3` when its code can be written (`code write: true`), `new_node/3` when the kind
  has a palette, `publish/3` when it writes a `stage` section and `preview/4` when its `preview`
  section names a form.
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
    views = Verifier.get_option(dsl, [:editor], :views, [])
    write = Keyword.get(Verifier.get_option(dsl, [:editor], :code, []), :write, false)
    stage = Enum.map([:publish, :label, :pill, :may], &Verifier.get_option(dsl, [:stage], &1))

    [
      @required,
      when?(:code in views, code: 2),
      when?(write, from_code: 3),
      when?(Verifier.get_entities(dsl, [:palette]) != [], new_node: 3),
      when?(Enum.any?(stage), publish: 3),
      when?(Verifier.get_option(dsl, [:preview], :form) != nil, preview: 4)
    ]
    |> Enum.concat()
  end

  defp when?(true, callbacks), do: callbacks
  defp when?(false, _callbacks), do: []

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
