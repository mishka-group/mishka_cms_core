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
  handed the document (`save/2`, `check/3`, `problems/2`, `marks/2`, `code/2`, `new_node/3` and `new_edge/4`) gets it in
  that same shape, never the builder's own structs. A kind therefore reads its document with plain
  map access and pattern matching, and needs no module of the builder's.

  Every callback takes `ctx`: the actor, the site, the record id from the address, the address
  params and the session token (`nil` before the session opens). `save/2`'s also carries `stamp`,
  and `check/3`'s carries `catch_up` (see `c:check/3`).

  ## The draft stamp

  A record two sessions edit must not take an older document over a newer one. A kind that can
  tell answers a `stamp` with `load/1` and with each `save/2`: any term that only its own draft
  save moves (a counter the save bumps, not the record's `updated_at`, which a rename or a publish
  moves too). The builder keeps the stamp on the session, hands it back in `save/2`'s
  `ctx.stamp` (the stamp of the document the session descends from), takes the new one from the
  answer, and passes it on when one session takes over another's document. A `save/2` handed a
  stamp other than the record's refuses with a sentence, such as "Someone saved a newer draft;
  reload to see it.", and the session keeps its unsaved edits. A session reopened on a record whose
  stamp is not its own takes the record's document (see `load/1`). A kind with no stamp gets `nil`
  and writes as it always did.

  A problem is a finding of the editor's Audit: a short sentence an admin can read, pinned to a
  node, a container or an edge when it has one, with a level. `:error` stops a publish, `:warning`
  and `:note` only show, and `:ok` is a check that passed (drawn green under Passed). Every other
  key is optional and makes the Audit's row richer: `rule` (the stable key of the finding's kind,
  which repeats fold on and fixes are named by), `group` (the heading it sits under, "Other" when
  left out), `detail` (why it matters), `suggestion` (what to do) and `fixes`
  (`[%{fix: key, label: words}]`, each run by `fix/5`, or by its own `run: {module, function}` when
  a plugin's finding names one). A kind that answers only `message` and `level` still works.

  Every callback after `problems/2` is optional, and each one turns on a part of the editor:

  | Callback | Turns on | Needed when |
  |---|---|---|
  | `code/2` | the Code view's text | the kind offers the `:code` view |
  | `from_code/3` | Apply in the Code view | `editor code write: true` |
  | `part_code/3`, `from_part_code/4` | the code drawer of one chosen part | — |
  | `snapshot/2` | opening a named draft or a version, and "Start again from the live version" | — |
  | `publish/3` | the publish button, its menu and the version pill | the kind writes a `stage` section |
  | `preview/4` | the Preview button | its `preview` section names a form |
  | `splice/4` | the kind's own rule for a step put on an edge | — (the builder's rule otherwise) |
  | `fix/5` | the Fix buttons of the Audit's rows | a problem names `fixes` |
  | `new_node/3` | the palette | the kind has a palette |
  | `new_edge/4`, `topics/1`, `overlay/3` | dragging an edge, the live overlay | — |
  | `marks/2` | small badges on nodes and containers, from the whole document | — |
  | `edge_colours/0` | edge tones of the kind's plugins, beside its own `edge_colours` | — |
  | `heex_fields/0` | the HEEx check on an agent's change | the document holds HEEx |

  ## An agent's HEEx

  An agent changes a kind's record through the same session a person does, and `check/3` holds it
  to the kind's own rules. A document that keeps HEEx in its data (a step's `template`, say) names
  those data keys with `heex_fields/0`. Every new value an agent's change brings under such a key,
  at any depth of the document, is held to `MishkaCmsCore.Runtime.AgentHeex`: it may read assigns,
  branch and loop, and call the helpers the runtime offers every template, and anything else
  refuses the whole change. A value the document already held may be moved or copied. A person's
  change is not checked by it.

  The kind's verifiers say what is missing when it compiles. An op handed back (`{:ops, ops,
  label}`) is a plain map the builder validates into its own op, as `new_node/3`'s are.
  """

  @type ctx :: %{
          required(:actor) => map() | nil,
          required(:site_id) => String.t() | nil,
          required(:id) => String.t() | nil,
          required(:params) => map(),
          required(:token) => String.t() | nil,
          optional(atom()) => term()
        }

  @typedoc "A fix a finding offers: the key `fix/5` is called with, the button's words and, for a plugin's own finding, the function that runs it."
  @type fix :: %{
          required(:fix) => String.t(),
          required(:label) => String.t(),
          optional(:run) => {module(), atom()}
        }

  @typedoc """
  One finding of the Audit. Only `message` and `level` are required. `field` names the field of
  the part (`node`, `container` or `edge`) the finding is about, such as `"url"`: a press on its
  row chooses the part and puts the cursor in that field of the Inspector, the one whose id ends
  in `-field-<field>` (a gervaz form's own cell id).
  """
  @type problem :: %{
          required(:message) => String.t(),
          required(:level) => :error | :warning | :note | :ok,
          optional(:rule) => String.t(),
          optional(:group) => String.t(),
          optional(:detail) => String.t() | nil,
          optional(:suggestion) => String.t() | nil,
          optional(:node) => String.t() | nil,
          optional(:container) => String.t() | nil,
          optional(:edge) => String.t() | nil,
          optional(:field) => String.t() | nil,
          optional(:fixes) => [fix()]
        }

  @typedoc """
  A chip beside the title in the top bar, such as the project or the site a record belongs to:
  its words, the title it shows on hover, and its tint (one of `:neutral`, `:info`, `:ok`,
  `:warning`, `:error`; `:neutral` when left out).
  """
  @type chip :: %{
          required(:label) => String.t(),
          optional(:title) => String.t() | nil,
          optional(:tone) => :neutral | :info | :ok | :warning | :error
        }

  @typedoc """
  The badges `marks/2` puts on the canvas: the id of a node or a container, and the short words
  drawn on it, each one pill (`%{"step_5" => ["Lines meet"]}`). A part left out has none. A mark
  about another part is `%{text: words, target: part_id}` (atom or string keys), and pressing it
  chooses that part and scrolls the canvas to it
  (`%{"step_3" => [%{text: "Start joins here", target: "trigger_1"}]}`); a mark with no target
  is only words.
  """
  @type marks :: %{optional(String.t()) => [mark()]}

  @typedoc "One mark of `marks/2`: its words, or its words and the part it is about."
  @type mark :: String.t() | %{required(:text) => String.t(), required(:target) => String.t()}

  @typedoc """
  An edge tone `edge_colours/0` adds: its name, the `tone` an edge is given, and one CSS colour for
  its line, ports and label, or `[line:, fill:, border:, ink:]` for a line and a tinted label, as
  the kind's own `graph` `edge_colours` takes them.
  """
  @type edge_colours :: [
          {String.t(),
           String.t() | [line: String.t(), fill: String.t(), border: String.t(), ink: String.t()]}
        ]

  @typedoc "A part of the document: a node, a container or an edge, by its id."
  @type target :: {:node | :container | :edge, String.t()}

  @typedoc """
  One thing wrong with hand-written code: a sentence an admin can read, the line it is on (`nil`
  when it has none) and the part it names (`nil` when it names none).
  """
  @type finding :: %{
          required(:message) => String.t(),
          required(:line) => pos_integer() | nil,
          required(:target) => target() | nil
        }

  @typedoc "An op as plain data, the shape `new_node/3` already hands back in `{:ops, ops, label}`."
  @type op :: map()

  @typedoc """
  What `snapshot/2` opens: a named draft or a version by the kind's own id, or the live version.
  The tabs of the History sheet that a kind adds on `builder:sheet:tabs` choose the shape.
  """
  @type snapshot_ref :: {:draft, String.t()} | {:version, String.t()} | :live | term()

  @type loaded :: %{
          required(:document) => map(),
          required(:title) => String.t(),
          optional(:crumbs) => [{String.t(), String.t()}],
          optional(:back) => String.t(),
          optional(:chips) => [chip()],
          optional(:hint) => String.t(),
          optional(:saved_at) => DateTime.t(),
          optional(:stamp) => term(),
          optional(:zone) => String.t(),
          optional(:meta) => map()
        }

  @typedoc "What `save/2` answers: when it was saved, the problems, and the record's new `stamp`."
  @type saved :: %{
          required(:saved_at) => DateTime.t(),
          required(:problems) => [problem()],
          optional(:stamp) => term()
        }

  @doc """
  Reads the record `ctx.id` names as the actor may see it, and turns it into the builder's
  document with what the top bar draws: the title, the crumbs (`{label, path}`, the last one drawn
  as a link before the title), the back path, the chips beside the title (`t:chip/0`), a `hint`
  (one line at the end of the canvas toolbar, such as how to move a card), when the record was
  last written (`saved_at`, the same clock `save/2` answers), the draft's `stamp` (see "The draft
  stamp"), the time zone the page's times are in (`zone`, such as "Europe/Berlin"; without it they
  are in the reader's own clock) and the kind's own meta. An editing session an admin left open is checked on their
  return: when the record's `stamp` is not the session's (or, for a kind with no stamp, the record
  was written after the session's last `saved_at`), the session takes the record's document. A refusal
  may carry its own sentence and a path on this site to
  land on instead, such as the kind's list: `{:error, {sentence, path}}`.
  """
  @callback load(ctx()) ::
              {:ok, loaded()}
              | {:error, :not_found | :forbidden | String.t() | {String.t(), String.t()}}

  @doc """
  Writes `document` to the record. Returns when it was saved, the problems the saved document
  has, which the builder draws on their nodes, and the record's new `stamp` when the kind keeps one.

  `ctx.stamp` is the stamp of the document the session descends from (`nil` for a kind that
  answers none). A kind refuses a stamp that is not the record's with a sentence, so a session
  never writes an older document over a draft someone saved after it (see "The draft stamp").
  """
  @callback save(document :: map(), ctx()) :: {:ok, saved()} | {:error, String.t()}

  @doc """
  Whether `op` may change `document`: the kind's own rules (a node only in a container, an edge to
  another container…). The refusal is the sentence the editor shows.

  `ctx.catch_up` is `true` when the builder puts in place a document the record already holds:
  a session catching up with a draft someone saved after it, or taking a version just restored.
  A rule about who may write a part (a script only some admins may write, say) skips such an
  op, since nobody in this session wrote it; it still runs for every change the session makes.
  """
  @callback check(op :: struct() | map(), document :: map(), ctx()) :: :ok | {:error, String.t()}

  @doc """
  The node a palette entry makes when it is pressed or dropped.

  An entry that sets something the document holds rather than adding a node (how a workflow
  starts, for one) answers `{:ops, ops, label}` instead: the builder makes those ops on the
  document as one undo step named `label`, through `check/3` like any other change. Such an entry
  says `pick: false` in its map, so a press makes it at once rather than picking it to be put in a
  container.

  Its `ctx` also carries `:selection`, what the page has chosen (`{type, id}`, or `nil`), so an
  entry that sets the chosen part knows which one.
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

  @doc """
  What is wrong with `document` as it stands, for the Audit, the count in the top bar and the
  publish check: every finding, not only the first, and the checks that passed as `:ok` findings
  when the kind wants them listed under Passed. See `t:problem/0`.
  """
  @callback problems(document :: map(), ctx()) :: [problem()]

  @doc """
  Small badges on nodes and containers that only the whole document can tell, such as "Lines
  meet" on the step where two lines join (`t:marks/0`). Node data is kept as it was written and
  goes stale when another part changes; marks are asked again each time the document changes (a
  change, a delete, undo, redo, another page's change), and never on a press that only chooses a
  part, pans or zooms, so the work they do counts on every change. The builder alone draws them,
  in its own chrome and never through the kind's `node_component` or `container_component`: one
  chip on the top edge of the part's card, and several marks on one part as one chip whose list
  opens from it, so short words read best.
  """
  @callback marks(document :: map(), ctx()) :: marks()

  @doc """
  Edge tones beyond the four of the kind's `graph` `edge_colours`, read each time the canvas or
  the Layers tab draws, so a plugin installed while the site runs brings its own colour: a kind
  whose edges are made by plugins (another extension's kind of pipe) answers each plugin's tone
  here (`t:edge_colours/0`). A tone is named by a string, so it never replaces one of the kind's
  own (`:plain`, `:ok`, `:no`, `:loop`); the first of two with one name wins. An edge whose tone
  no one names is drawn plain (`MishkaCmsCore.Builder.Kind.Info.edge_tones/1`).
  """
  @callback edge_colours() :: edge_colours()

  @doc """
  The text of the Code view, in the kind's `editor code language`. With `write: true` it is the
  text `from_code/3` reads back, so the same document comes out of it.
  """
  @callback code(document :: map(), ctx()) :: String.t()

  @doc "PubSub topics the open editor follows besides its own session topic."
  @callback topics(ctx()) :: [String.t()]

  @doc """
  Turns a message heard on one of `topics/1` into the live state drawn over the document (run
  dots, a status line). `:ignore` leaves the overlay as it is.

  `{:ok, overlay, :audit}` also has the builder work the Audit out again, its findings and its
  insight cards, for a message that changes what a check reads outside the document (a run that
  ended, so "never tried" no longer holds). The document itself is untouched.
  """
  @callback overlay(message :: term(), overlay :: map(), ctx()) ::
              {:ok, map()} | {:ok, map(), :audit} | :ignore

  @doc """
  Turns the Code view's text back into a document, for Apply. `document` is the one the text was
  made from. Every finding is listed and nothing is applied while one stands; the builder applies
  the answer as one undo step, through `builder:code:before_apply`.
  """
  @callback from_code(text :: String.t(), document :: map(), ctx()) ::
              {:ok, map()} | {:error, [finding()]}

  @doc """
  The code of one part, for the code drawer under the canvas. `:none` when the part has no code
  of its own (the drawer then says so).
  """
  @callback part_code(target(), document :: map(), ctx()) :: {:ok, String.t()} | :none

  @doc """
  Turns one part's code back into the smallest ops that make it so (rename, set data, set an
  edge), applied as one undo step.
  """
  @callback from_part_code(target(), text :: String.t(), document :: map(), ctx()) ::
              {:ok, [op()]} | {:error, [finding()]}

  @doc """
  A document the record kept: a named draft, a version or the live version, with the words that
  name it ("v2", "Before the loop"). It is drawn read-only to look at, or put in place of the
  working document as one undo step.
  """
  @callback snapshot(snapshot_ref(), ctx()) ::
              {:ok, map(), label :: String.t()} | {:error, String.t()}

  @doc """
  Publishes `document`, already saved and free of `:error` problems. `params` are what the
  `stage publish` window sent (`%{}` without one). `said` is the sentence the editor shows.
  """
  @callback publish(document :: map(), params :: map(), ctx()) ::
              {:ok, %{said: String.t()}} | {:error, String.t()}

  @doc """
  Starts (`:start`) or stops (`:stop`) a try-out of `document`, with what the `preview form`
  window sent. The editor follows `topics` while the preview is open and hands what it hears to
  `overlay/3`; `said` is the sentence it shows.
  """
  @callback preview(:start | :stop, params :: map(), document :: map(), ctx()) ::
              {:ok, %{topics: [String.t()], said: String.t()}} | {:error, String.t()}

  @doc """
  Puts a palette entry (a map) or a node already on the canvas (its id) on `edge`, between the
  two cards it joins. Answers the ops, made as one undo step named `label`. A kind that does not
  answer it gets the builder's rule: a new container holding the node, the edge led into it and a
  plain edge on to where it went.
  """
  @callback splice(entry_or_node :: map() | String.t(), edge :: map(), document :: map(), ctx()) ::
              {:ops, [op()], label :: String.t()} | {:error, String.t()}

  @doc """
  Runs the fix `fix` of the finding kind `rule` on the parts `targets` (one for a row, every one of
  a folded row for "Fix all"). `{:ops, ops, label}` makes the ops as one undo step named `label`
  ("Removed 2 empty groups"), through `check/3` like any other change; `{:window, module}` opens
  one of the kind's windows instead; `{:error, sentence}` refuses, said under the row, such as when
  the finding no longer stands. A fix is offered only when one small change a person can undo
  clears it.
  """
  @callback fix(
              rule :: String.t(),
              fix :: String.t(),
              targets :: [target()],
              document :: map(),
              ctx()
            ) ::
              {:ops, [op()], label :: String.t()} | {:window, module()} | {:error, String.t()}

  @doc """
  The data keys whose values are HEEx, such as `["template"]`: every new value an agent's change
  brings under one of them is held to `MishkaCmsCore.Runtime.AgentHeex` (see "An agent's HEEx").
  Read through `MishkaCmsCore.Builder.Kind.Info.heex_fields/1`, which answers `[]` for a document
  that does not answer it.
  """
  @callback heex_fields() :: [String.t() | atom()]

  @optional_callbacks code: 2,
                      fix: 5,
                      topics: 1,
                      overlay: 3,
                      new_node: 3,
                      new_edge: 4,
                      from_code: 3,
                      part_code: 3,
                      from_part_code: 4,
                      snapshot: 2,
                      publish: 3,
                      preview: 4,
                      splice: 4,
                      marks: 2,
                      edge_colours: 0,
                      heex_fields: 0
end
