# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Topbar do
  @moduledoc """
  At most one `topbar action` takes `place: :title`, since the title is one press, and a `tone` an
  action names is a function of one argument (the editor's ctx), so the builder can always tint
  the chip it draws.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)
    actions = Verifier.get_entities(dsl, [:topbar])

    with :ok <- one_title(module, actions) do
      Enum.find_value(actions, :ok, &tone_error(module, &1))
    end
  end

  defp tone_error(module, action) do
    case tone(module, action) do
      :ok -> nil
      error -> error
    end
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

  defp tone(_module, %{tone: nil}), do: :ok

  defp tone(module, %{name: name, tone: {answerer, function}}) do
    case Code.ensure_compiled(answerer) == {:module, answerer} and
           function_exported?(answerer, function, 1) do
      true ->
        :ok

      false ->
        error(
          module,
          [:topbar, :action, name, :tone],
          "#{inspect(answerer)}.#{function}/1 does not exist; it is called with the editor's ctx"
        )
    end
  end

  defp error(module, path, message),
    do: {:error, DslError.exception(module: module, path: path, message: message)}
end
