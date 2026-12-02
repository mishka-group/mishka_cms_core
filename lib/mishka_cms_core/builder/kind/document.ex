# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Document do
  @moduledoc """
  What an editor kind's document module answers: how the builder reads, checks and writes the one
  record a kind edits. A kind names it in its `editor` section (`document MyExtensionWeb.Builder.Document`).

  The builder owns the editing machine (session, undo, autosave, presence); the document module owns
  the record. `load/1` turns the record into the builder's document, and `save/2` turns it back.
  Nothing else touches storage.

  The document is plain data both ways. `load/1` answers it as plain maps and lists (for a `:graph`
  kind: `containers`, `nodes`, `edges` and `meta`, each item a map), and every callback that is
  handed the document (`save/2`, `check/3`, `problems/2`, `code/2`, `new_node/3` and `new_edge/4`) gets it in
  that same shape, never the builder's own structs. A kind therefore reads its document with plain
  map access and pattern matching, and needs no module of the builder's.

  Every callback takes `ctx`: the actor, the site, the record id from the address, the address
  params and the session token (`nil` before the session opens).

  A problem is a short sentence an admin can read, pinned to a node or an edge when it has one,
  with a level: `:error` stops a publish, `:warning` only shows.

  `code/2`, `topics/1`, `overlay/3`, `new_node/3` and `new_edge/4` are optional. A kind with the `:code` view
  answers `code/2`; a kind with a palette answers `new_node/3`. The kind's verifiers say so when
  it compiles.
  """

  @type ctx :: %{
          required(:actor) => map() | nil,
          required(:site_id) => String.t() | nil,
          required(:id) => String.t() | nil,
          required(:params) => map(),
          required(:token) => String.t() | nil,
          optional(atom()) => term()
        }

  @type problem :: %{
          required(:message) => String.t(),
          required(:level) => :error | :warning,
          optional(:node) => String.t() | nil,
          optional(:edge) => String.t() | nil
        }

  @type loaded :: %{
          required(:document) => map(),
          required(:title) => String.t(),
          optional(:crumbs) => [{String.t(), String.t()}],
          optional(:back) => String.t(),
          optional(:chips) => [map()],
          optional(:meta) => map()
        }

  @doc """
  Reads the record `ctx.id` names as the actor may see it, and turns it into the builder's
  document with what the top bar draws: the title, the crumbs (`{label, path}`), the back path,
  chips and the kind's own meta.
  """
  @callback load(ctx()) :: {:ok, loaded()} | {:error, :not_found | :forbidden | String.t()}

  @doc """
  Writes `document` to the record. Returns when it was saved and the problems the saved document
  has, which the builder draws on their nodes.
  """
  @callback save(document :: map(), ctx()) ::
              {:ok, %{saved_at: DateTime.t(), problems: [problem()]}} | {:error, String.t()}

  @doc """
  Whether `op` may change `document`: the kind's own rules (a node only in a container, an edge to
  another container…). The refusal is the sentence the editor shows.
  """
  @callback check(op :: struct() | map(), document :: map(), ctx()) :: :ok | {:error, String.t()}

  @doc """
  The node a palette entry makes when it is pressed or dropped.

  An entry that sets something the document holds rather than adding a node (how a workflow
  starts, for one) answers `{:ops, ops, label}` instead: the builder makes those ops on the
  document as one undo step named `label`, through `check/3` like any other change. Such an entry
  says `pick: false` in its map, so a press makes it at once rather than picking it to be put in a
  container.
  """
  @callback new_node(palette_entry :: map(), document :: map(), ctx()) ::
              {:ok, map()} | {:ops, [map()], String.t()} | {:error, String.t()}

  @doc """
  The edge an admin makes by dragging a line from the card `from` to the card `to` on the canvas
  (the kind's `graph` section says `connect true`, the default). `from` and `to` are the ids of
  two containers, or of two nodes when the kind's edges join nodes.

  `{:ok, edge}` is the edge to add, a map with at least `from` and `to`; the builder gives it an id
  when it has none and adds it through `check/3` like any other change. `{:ops, ops, label}` makes
  several changes as one undo step. `{:window, module}` opens one of the kind's windows instead
  (a form the admin fills first), and `{:error, sentence}` refuses the line with a sentence the
  editor shows. A kind that does not answer it makes a plain `%{from: from, to: to}` edge.
  """
  @callback new_edge(from :: String.t(), to :: String.t(), document :: map(), ctx()) ::
              {:ok, map()}
              | {:ops, [map()], String.t()}
              | {:window, module()}
              | {:error, String.t()}

  @doc "What is wrong with `document` as it stands, for the editor and the publish check."
  @callback problems(document :: map(), ctx()) :: [problem()]

  @doc "The read-only text of the Code view."
  @callback code(document :: map(), ctx()) :: String.t()

  @doc "PubSub topics the open editor follows besides its own session topic."
  @callback topics(ctx()) :: [String.t()]

  @doc """
  Turns a message heard on one of `topics/1` into the live state drawn over the document (run
  dots, a status line). `:ignore` leaves the overlay as it is.
  """
  @callback overlay(message :: term(), overlay :: map(), ctx()) :: {:ok, map()} | :ignore

  @optional_callbacks code: 2, topics: 1, overlay: 3, new_node: 3, new_edge: 4
end
