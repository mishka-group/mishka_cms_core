# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Stage do
  @moduledoc """
  The window a kind's `stage publish` or `preview form` opens is a module that exists, and the
  `{module, function}` of its `stage read`, `stage label`, `stage pill`, `stage may`,
  `stage locked` or `stage state` is a function of one argument (the editor's ctx), so a press
  never reaches a form or a label the builder cannot draw.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)

    with :ok <- window(module, [:stage, :publish], Verifier.get_option(dsl, [:stage], :publish)),
         :ok <- window(module, [:preview, :form], Verifier.get_option(dsl, [:preview], :form)),
         :ok <- answers(module, [:stage, :read], Verifier.get_option(dsl, [:stage], :read)),
         :ok <- answers(module, [:stage, :label], Verifier.get_option(dsl, [:stage], :label)),
         :ok <- answers(module, [:stage, :pill], Verifier.get_option(dsl, [:stage], :pill)),
         :ok <- answers(module, [:stage, :may], Verifier.get_option(dsl, [:stage], :may)),
         :ok <- answers(module, [:stage, :locked], Verifier.get_option(dsl, [:stage], :locked)) do
      answers(module, [:stage, :state], Verifier.get_option(dsl, [:stage], :state))
    end
  end

  defp window(_module, _path, nil), do: :ok

  defp window(module, path, {:window, window}) do
    case Code.ensure_compiled(window) do
      {:module, ^window} ->
        :ok

      {:error, _reason} ->
        error(module, path, "the window #{inspect(window)} it opens does not exist")
    end
  end

  defp answers(module, path, {answerer, function}) do
    case Code.ensure_compiled(answerer) == {:module, answerer} and
           function_exported?(answerer, function, 1) do
      true ->
        :ok

      false ->
        error(
          module,
          path,
          "#{inspect(answerer)}.#{function}/1 does not exist; it is called with the editor's ctx"
        )
    end
  end

  defp answers(_module, _path, _text_or_nil), do: :ok

  defp error(module, path, message),
    do: {:error, DslError.exception(module: module, path: path, message: message)}
end
