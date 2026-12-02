# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Editor do
  @moduledoc """
  A kind writes its `editor` section with a `key` and a `label`, and the key is not one of the page
  editor's four sections (`MishkaCmsCore.Runtime.Authoring.Section.names/0`), whose sessions and
  builder events already carry those names.
  """
  use Spark.Dsl.Verifier

  alias MishkaCmsCore.Runtime.Authoring.Section
  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)

    case {Verifier.get_option(dsl, [:editor], :key), Verifier.get_option(dsl, [:editor], :label)} do
      {nil, _label} ->
        error(module, [:editor, :key], "an editor kind needs `editor do key \"...\" end`")

      {_key, nil} ->
        error(module, [:editor, :label], "an editor kind needs `editor do label \"...\" end`")

      {key, _label} ->
        page_section(module, key)
    end
  end

  defp page_section(module, key) do
    case key in Section.names() do
      true ->
        error(
          module,
          [:editor, :key],
          "#{inspect(key)} is a page editor section; an editor kind takes a key of its own, such as \"my_extension.thing\""
        )

      false ->
        :ok
    end
  end

  defp error(module, path, message),
    do: {:error, DslError.exception(module: module, path: path, message: message)}
end
