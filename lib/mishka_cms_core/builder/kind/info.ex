# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.Kind.Info do
  @moduledoc """
  Reads an editor kind (`MishkaCmsCore.Builder.Kind`): one function per option of each section
  (`editor_key/1`, `editor_document!/1`, `graph_zoom/1`, `stage_label/1`, `preview_form/1`,
  `audit_template/1`…) and
  the entities of `palette/1`, `rail/1`, `toolbar/1` and `topbar/1`.

  A few answers are read from more than one option: `tree?/1` (whether the right rail offers the
  Layers tab), `stage?/1` (whether the top bar has the publish button), `preview?/1` (whether it
  has the Preview button), `marks?/1` (whether its nodes and containers carry marks),
  `topbar_at/2` (the top bar actions of one place) and `edge_tones/1` (every edge tone's four
  colours).
  """

  alias MishkaCmsCore.Builder.Kind.Dsl.Action

  @typedoc "The four colours an edge tone is drawn with."
  @type tone_colours :: %{line: String.t(), fill: String.t(), border: String.t(), ink: String.t()}
  use Spark.InfoGenerator,
    extension: MishkaCmsCore.Builder.Kind.Dsl,
    sections: [
      :editor,
      :graph,
      :chrome,
      :palette,
      :rail,
      :toolbar,
      :topbar,
      :stage,
      :preview,
      :audit
    ]

  @doc """
  Whether the right rail offers a Layers tab: the kind's `palette tree` when it writes one, else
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

  @doc """
  Whether the canvas draws marks on the kind's nodes and containers: the kind's document answers
  `marks/2` (`MishkaCmsCore.Builder.Kind.Document`). A kind without it is never asked.
  """
  @spec marks?(module()) :: boolean()
  def marks?(kind), do: answers?(kind, :marks, 2)

  @doc """
  The kind's top bar actions drawn at `place`: `:bar` (buttons in the row), `:status` (chips on
  the title block's status line), `:title` (the press of the title; one at most) or `:more`
  (entries of the More menu), in the order the kind wrote them. Each action's `shown` is not
  asked here; the editor asks it with its ctx.
  """
  @spec topbar_at(module(), :bar | :status | :title | :more) :: [Action.t()]
  def topbar_at(kind, place), do: kind |> topbar() |> Enum.filter(&(&1.place == place))

  @doc """
  The colours of every edge tone (`:plain`, `:ok`, `:no`, `:loop`, and each tone the kind's
  document adds with `edge_colours/0`, by its string name) as `%{line, fill, border, ink}`. A tone
  given one colour keeps today's look: a white label with its border and its words in the line's
  colour. A tone given as `[line:, fill:, border:, ink:]` fills what it leaves out the same way.
  """
  @spec edge_tones(module()) :: %{(atom() | String.t()) => tone_colours()}
  def edge_tones(kind) do
    own =
      kind
      |> graph_edge_colours!()
      |> Map.new(fn {tone, colours} -> {tone, tone_colours(colours)} end)

    kind
    |> added_tones()
    |> Enum.reverse()
    |> Map.new(fn {tone, colours} -> {tone, tone_colours(colours)} end)
    |> Map.merge(own)
  end

  defp added_tones(kind) do
    case answers?(kind, :edge_colours, 0) do
      true -> Enum.filter(editor_document!(kind).edge_colours(), &is_binary(elem(&1, 0)))
      false -> []
    end
  end

  @doc """
  The data keys of the kind's document that hold HEEx, as strings, from its document's
  `heex_fields/0` (`MishkaCmsCore.Builder.Kind.Document`); `[]` when the document answers none.
  """
  @spec heex_fields(module()) :: [String.t()]
  def heex_fields(kind) do
    case answers?(kind, :heex_fields, 0) do
      true -> editor_document!(kind).heex_fields() |> List.wrap() |> Enum.map(&to_string/1)
      false -> []
    end
  end

  defp tone_colours(line) when is_binary(line),
    do: %{line: line, fill: "#ffffff", border: line, ink: line}

  defp tone_colours(colours) do
    line = Keyword.fetch!(colours, :line)

    %{
      line: line,
      fill: Keyword.get(colours, :fill, "#ffffff"),
      border: Keyword.get(colours, :border, line),
      ink: Keyword.get(colours, :ink, line)
    }
  end

  defp answers?(kind, function, arity) do
    document = editor_document!(kind)
    Code.ensure_loaded?(document) and function_exported?(document, function, arity)
  end
end
