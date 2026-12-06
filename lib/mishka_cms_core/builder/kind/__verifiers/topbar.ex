# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Topbar do
  @moduledoc """
  At most one `topbar action` takes `place: :title`, since the title is one press, and a `tone` or
  a `shown` an action names is a function of one argument (the editor's ctx), so the builder can
  always tint the chip it draws and ask whether a person sees the action.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)
    actions = Verifier.get_entities(dsl, [:topbar])

    with :ok <- one_title(module, actions) do
      Enum.find_value(actions, :ok, &answerer_error(module, &1))
    end
  end

  defp answerer_error(module, %{name: name} = action) do
    Enum.find_value([:tone, :shown], &one_argument(module, name, &1, Map.fetch!(action, &1)))
  end

  defp one_title(module, actions) do
    case Enum.filter(actions, &(&1.place == :title)) do
      [_second, _first | _rest] = titles ->
        names = Enum.map_join(titles, ", ", &inspect(&1.name))

        error(
          module,
          [:topbar, :action],
          "only one action may take the title's place, not #{names}"
        )

      _one_or_none ->
        :ok
    end
  end

  defp one_argument(_module, _name, _option, nil), do: nil

  defp one_argument(module, name, option, {answerer, function}) do
    case Code.ensure_compiled(answerer) == {:module, answerer} and
           function_exported?(answerer, function, 1) do
      true ->
        nil

      false ->
        error(
          module,
          [:topbar, :action, name, option],
          "#{inspect(answerer)}.#{function}/1 does not exist; it is called with the editor's ctx"
        )
    end
  end

  defp error(module, path, message),
    do: {:error, DslError.exception(module: module, path: path, message: message)}
end
