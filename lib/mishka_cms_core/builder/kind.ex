# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind do
  @moduledoc """
  An editor kind: a document the builder edits that is not a page. An extension describes it once
  with this Spark DSL and the builder draws the editor around it: its canvas, palette, rail,
  toolbar and top bar, the session, undo, autosave and who holds the record.

      defmodule MyExtensionWeb.Builder.WorkflowKind do
        use MishkaCmsCore.Builder.Kind

        editor do
          key "my_extension.workflow"
          label "Workflow builder"
          canvas :graph
          editing :single
          views [:canvas, :outline, :code]
          permissions ["admin:dashboard:my_extension:workflow"]
          document MyExtensionWeb.Builder.Document
        end

        graph do
          zoom min: 60, max: 130, step: 10
          node_component {MyExtensionWeb.Builder.Nodes, :step}
        end

        palette do
          tab :steps, label: "Steps", entries: {MyExtensionWeb.Builder.Library, :steps}
        end

        rail do
          tab :step, label: "Step", selection: :node, render: MyExtensionWeb.Builder.StepRail
        end

        toolbar do
          action :tidy, run: :tidy
        end
      end

  The sections are documented in `MishkaCmsCore.Builder.Kind.Dsl` and read back with
  `MishkaCmsCore.Builder.Kind.Info`. The `document` module implements
  `MishkaCmsCore.Builder.Kind.Document`. A kind that misses its key, label or document, names a
  canvas the builder has not, or a document module that does not answer the callbacks its views
  and palette need, fails when it compiles.

  The contract lives in the core so an extension describes its kind with no dependency on the
  builder. The extension adds its kind on the `builder:kinds` registry
  (`MishkaCmsCore.Builder.Events`), and the builder reads it with `all/0` and `fetch/1`.
  """

  use Spark.Dsl, default_extensions: [extensions: [MishkaCmsCore.Builder.Kind.Dsl]]
end
