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
  `MishkaCmsCore.Builder.Kind.Document`. A kind that misses its key, label or document, or a
  document module that does not answer the callbacks its views and palette need, fails when it
  compiles. Its `canvas` names an entry of the `builder:canvases` registry, which is read at run
  time, so the builder checks it when it opens the editor.

  The builder opens a kind at its own address, `/runtime/builder/<key>/<id>`. An extension that
  wants the editor under an address of its own points a route at the builder's page with the
  kind's key as the action, and declares no page of its own:

      {:live, "/my_extension/workflows/:id/edit", MishkaCmsBuilderWeb.Live.BuilderLive,
       :"my_extension.workflow"}

  The contract lives in the core so an extension describes its kind with no dependency on the
  builder. The extension adds its kind on the `builder:kinds` registry
  (`MishkaCmsCore.Builder.Events`):

      defmodule MyExtension.Plugins.BuilderKind do
        use MishkaInstaller.Event.Hook, event: "builder:kinds"

        @impl true
        def call(%{kinds: kinds} = payload),
          do: {:reply, %{payload | kinds: kinds ++ [MyExtensionWeb.Builder.WorkflowKind]}}
      end

  and the builder reads it with `all/0` and `fetch/1`, and opens it for whom `allowed?/2` lets in.
  """

  use Spark.Dsl, default_extensions: [extensions: [MishkaCmsCore.Builder.Kind.Dsl]]

  require Logger
  require MishkaCmsCore.Runtime.Authoring.Strict

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Builder.Kind.Info
  alias MishkaCmsCore.Runtime.Authoring.Strict

  @doc """
  Every kind the `builder:kinds` plugins add, in their order. An entry that is not a
  `use MishkaCmsCore.Builder.Kind` module is left out, and of two kinds with one key the first is
  kept and the second is logged.
  """
  @spec all() :: [module()]
  def all do
    added = Events.collect_appended(:kinds, [])

    added
    |> Enum.filter(&kind?/1)
    |> Enum.reduce([], &keep_first/2)
    |> Enum.reverse()
  end

  @doc "The kind whose `editor` key is `key`."
  @spec fetch(String.t()) :: {:ok, module()} | :error
  def fetch(key) when is_binary(key) do
    case Enum.find(all(), &(Info.editor_key!(&1) == key)) do
      nil -> :error
      kind -> {:ok, kind}
    end
  end

  @doc """
  Whether `actor` may open `kind`'s editor: holding any of its `permissions`, or any admin when it
  lists none. Nobody signed out may.
  """
  @spec allowed?(module(), map() | nil) :: boolean()
  def allowed?(_kind, nil), do: false

  def allowed?(kind, actor) do
    case Info.editor_permissions!(kind) do
      [] ->
        true

      permissions ->
        AccessPermissions.match?(AccessPermissions.with_permissions(actor), %{},
          permissions: permissions
        )
    end
  end

  defp kind?(entry) do
    case Spark.Dsl.is?(entry, __MODULE__) do
      true ->
        true

      false ->
        Strict.violation!(
          "Builder.Kind.all/0",
          "builder:kinds answered #{inspect(entry)}, which is not a `use MishkaCmsCore.Builder.Kind` module"
        )

        false
    end
  end

  defp keep_first(kind, kept) do
    key = Info.editor_key!(kind)

    case Enum.find(kept, &(Info.editor_key!(&1) == key)) do
      nil ->
        [kind | kept]

      first ->
        Logger.warning(
          "[Builder] builder:kinds added #{inspect(kind)} with the key #{inspect(key)}, " <>
            "which #{inspect(first)} already has; #{inspect(first)} is the one used"
        )

        kept
    end
  end
end
