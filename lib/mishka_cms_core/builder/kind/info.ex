# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Info do
  @moduledoc """
  Reads an editor kind (`MishkaCmsCore.Builder.Kind`): one function per option of each section
  (`editor_key/1`, `editor_document!/1`, `graph_zoom/1`, `stage_label/1`, `preview_form/1`…) and
  the entities of `palette/1`, `rail/1`, `toolbar/1` and `topbar/1`.

  Three answers are read from more than one option: `tree?/1` (whether the left panel offers the
  Layers tab), `stage?/1` (whether the top bar has the publish button) and `preview?/1` (whether
  it has the Preview button).
  """
  use Spark.InfoGenerator,
    extension: MishkaCmsCore.Builder.Kind.Dsl,
    sections: [:editor, :graph, :chrome, :palette, :rail, :toolbar, :topbar, :stage, :preview]

  @doc """
  Whether the left panel offers a Layers tab: the kind's `palette tree` when it writes one, else
  `true` for a `:graph` canvas and `false` for any other.
  """
  @spec tree?(module()) :: boolean()
  def tree?(kind) do
    case palette_tree(kind) do
      {:ok, tree} -> tree
      :error -> editor_canvas!(kind) == :graph
    end
  end

  @doc """
  Whether the top bar draws the publish button, its menu and the version pill: the kind's
  document answers `publish/3`. The kind's `stage` section says how they read.
  """
  @spec stage?(module()) :: boolean()
  def stage?(kind), do: answers?(kind, :publish, 3)

  @doc """
  Whether the top bar draws the Preview button: the kind's document answers `preview/4`. The
  kind's `preview` section says what it reads and which form it opens first.
  """
  @spec preview?(module()) :: boolean()
  def preview?(kind), do: answers?(kind, :preview, 4)

  defp answers?(kind, function, arity) do
    document = editor_document!(kind)
    Code.ensure_loaded?(document) and function_exported?(document, function, arity)
  end
end
