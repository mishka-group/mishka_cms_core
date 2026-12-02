# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Builder.TestDocument do
  @moduledoc """
  Test document of an editor kind: a graph held in the ctx's params, every op allowed but a
  `:forbidden` one.
  """
  @behaviour MishkaCmsCore.Builder.Kind.Document

  @impl true
  def load(%{params: %{"document" => document}}),
    do: {:ok, %{document: document, title: "Test graph"}}

  def load(_ctx), do: {:error, :not_found}

  @impl true
  def save(document, ctx),
    do: {:ok, %{saved_at: DateTime.utc_now(), problems: problems(document, ctx)}}

  @impl true
  def check(%{kind: :forbidden}, _document, _ctx), do: {:error, "This change is not allowed."}
  def check(_op, _document, _ctx), do: :ok

  @impl true
  def new_node(%{type: type}, _document, _ctx), do: {:ok, %{id: "new", type: type}}

  @impl true
  def problems(%{nodes: []}, _ctx), do: [%{message: "Add a node.", level: :warning}]
  def problems(_document, _ctx), do: []

  @impl true
  def code(document, _ctx), do: inspect(document, pretty: true)

  @doc "The palette entries of the test kind."
  @spec entries(map()) :: [map()]
  def entries(_ctx), do: [%{type: "note", label: "Note"}]
end

defmodule MishkaCmsCore.Test.Builder.TestKind do
  @moduledoc "Test editor kind: a graph of notes, the shape an extension's kind takes."
  use MishkaCmsCore.Builder.Kind

  alias MishkaCmsCore.Test.Builder.TestDocument

  editor do
    key "test.graph"
    label "Test graph"
    canvas(:graph)
    editing(:single)
    views([:canvas, :code])
    permissions(["admin:dashboard:test"])
    document(TestDocument)
  end

  graph do
    zoom(min: 50, max: 150, step: 25)
    node_component({TestDocument, :node})
  end

  palette do
    tab(:notes, label: "Notes", entries: {TestDocument, :entries})
  end

  rail do
    tab(:note, label: "Note", selection: :node, render: TestDocument)
    tab(:assistant, label: "Assistant", render: :assistant)
  end

  toolbar do
    action :tidy, run: :tidy
    action :add_group, label: "Group", run: {:op, :add_container}
  end

  topbar do
    action :publish, label: {TestDocument, :code}, primary: true, run: {:window, TestDocument}
  end
end
