# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.KitBundles do
  @moduledoc """
  The UI-kit bundles the tests read, decoded once per test run.

  A Chelekom bundle is megabytes of JSON, and several modules read the same committed fixture, each
  decoding it again. The fixtures do not change while the suite runs, so the decoded bundle is kept
  in `:persistent_term`, one key per file, written the first time the file is asked for. Two tests
  asking at once both decode it and store the same value.
  """

  @doc "The bundle at `path`, decoded."
  @spec decoded(Path.t()) :: map()
  # sobelow_skip ["Traversal.FileModule"]
  # A committed fixture a test names, never a path from a request.
  def decoded(path) do
    key = {__MODULE__, Path.expand(path)}

    case :persistent_term.get(key, nil) do
      nil ->
        bundle = path |> File.read!() |> Jason.decode!()
        :persistent_term.put(key, bundle)
        bundle

      bundle ->
        bundle
    end
  end

  @doc "The components of the bundle at `path`."
  @spec components(Path.t()) :: [map()]
  def components(path), do: path |> decoded() |> Map.fetch!("components")
end
