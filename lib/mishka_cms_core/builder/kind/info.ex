# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Info do
  @moduledoc """
  Reads an editor kind (`MishkaCmsCore.Builder.Kind`): one function per option of each section
  (`editor_key/1`, `editor_document!/1`, `graph_zoom/1`…) and the entities of `palette/1`,
  `rail/1`, `toolbar/1` and `topbar/1`.
  """
  use Spark.InfoGenerator,
    extension: MishkaCmsCore.Builder.Kind.Dsl,
    sections: [:editor, :graph, :chrome, :palette, :rail, :toolbar, :topbar]
end
