# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Verifiers.Graph do
  @moduledoc "A `:graph` kind's zoom range runs from `min` up to `max`."
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    zoom = Verifier.get_option(dsl, [:graph], :zoom, [])

    case Keyword.get(zoom, :min, 60) <= Keyword.get(zoom, :max, 130) do
      true ->
        :ok

      false ->
        {:error,
         DslError.exception(
           module: Verifier.get_persisted(dsl, :module),
           path: [:graph, :zoom],
           message: "the zoom's min #{zoom[:min]} is larger than its max #{zoom[:max]}"
         )}
    end
  end
end
