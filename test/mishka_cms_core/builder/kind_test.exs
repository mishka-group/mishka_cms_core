# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.KindTest do
  @moduledoc """
  An editor kind is a Spark DSL: a kind an extension writes compiles and reads back, and a kind
  the builder could not open fails when it compiles, not when an admin opens it.
  """
  use ExUnit.Case, async: true

  import Spark.Test

  alias MishkaCmsCore.Builder.Kind.Dsl.Action
  alias MishkaCmsCore.Builder.Kind.Dsl.PaletteTab
  alias MishkaCmsCore.Builder.Kind.Dsl.RailTab
  alias MishkaCmsCore.Builder.Kind.Info
  alias MishkaCmsCore.Test.Builder.TestDocument
  alias MishkaCmsCore.Test.Builder.TestKind
  alias Spark.Error.DslError

  @moduletag :unit

  defmodule NoCode do
    @moduledoc false
    def load(_ctx), do: {:error, :not_found}
    def save(_document, _ctx), do: {:error, "no"}
    def check(_op, _document, _ctx), do: :ok
    def problems(_document, _ctx), do: []
  end

  defmodule Full do
    @moduledoc false
    @behaviour MishkaCmsCore.Builder.Kind.Document

    @impl true
    def load(_ctx), do: {:error, :not_found}
    @impl true
    def save(_document, _ctx), do: {:error, "no"}
    @impl true
    def check(_op, _document, _ctx), do: :ok
    @impl true
    def problems(_document, _ctx), do: []
    @impl true
    def new_node(_entry, _document, _ctx), do: {:error, "no"}
    @impl true
    def code(_document, _ctx), do: "{}"
    @impl true
    def from_code(_text, _document, _ctx),
      do: {:error, [%{message: "Line 1: a bracket is missing.", line: 1, target: nil}]}

    @impl true
    def part_code({:node, _id}, _document, _ctx), do: {:ok, "{}"}
    def part_code(_target, _document, _ctx), do: :none
    @impl true
    def from_part_code(_target, _text, _document, _ctx), do: {:ok, []}
    @impl true
    def snapshot(:live, _ctx), do: {:ok, %{containers: [], nodes: [], edges: []}, "v1"}
    def snapshot(_ref, _ctx), do: {:error, "That draft is gone."}
    @impl true
    def publish(_document, _params, _ctx), do: {:ok, %{said: "v1 is live."}}
    @impl true
    def preview(_how, _params, _document, _ctx), do: {:ok, %{topics: [], said: "Started."}}
    @impl true
    def splice(_entry, _edge, _document, _ctx), do: {:error, "Not on this edge."}
    @impl true
    def marks(_document, _ctx), do: %{"step_5" => ["Lines meet"]}

    def entries(_ctx), do: []
    def label(_ctx), do: "Publish v3"
    def pill(_ctx), do: "v3 draft · v2 live"
    def may?(ctx), do: Map.get(ctx, :publisher?, false)
    def locked(_ctx), do: "A project publisher publishes it."
    def tone(_ctx), do: :info
    def state(_ctx), do: :changes
  end

  defmodule Toned do
    @moduledoc false
    @behaviour MishkaCmsCore.Builder.Kind.Document

    @impl true
    def load(_ctx), do: {:error, :not_found}
    @impl true
    def save(_document, _ctx), do: {:error, "no"}
    @impl true
    def check(_op, _document, _ctx), do: :ok
    @impl true
    def problems(_document, _ctx), do: []
    @impl true
    def edge_colours,
      do: [{"timeout", [line: "#0e7490", fill: "#ecfeff"]}, {"late", "#a16207"}]

    @impl true
    def heex_fields, do: [:template, "body"]
  end

  defmodule Window do
    @moduledoc false
  end

  defmodule OwnRouter do
    @moduledoc false
    def routes(_input, _opts), do: %{}
    def route(_edge, _input, _opts), do: nil
  end

  defmodule OwnLayout do
    @moduledoc false
    def tidy(graph, _opts), do: graph
    def land(_graph, _container, _opts), do: {8, 8}
    def settle(_graph, _moved, _opts), do: []
  end

  describe "a kind an extension writes" do
    test "compiles and reads back every section" do
      assert Info.editor_key!(TestKind) == "test.graph"
      assert Info.editor_document!(TestKind) == TestDocument
      assert Info.editor_canvas!(TestKind) == :graph
      assert Info.editor_editing!(TestKind) == :single
      assert Info.editor_autosave!(TestKind) == :each_change
      assert Info.editor_hold_idle!(TestKind) == :timer.minutes(10)
      assert Info.editor_persists!(TestKind)
      assert Info.graph_zoom!(TestKind) == [min: 50, max: 150, step: 25]
      assert Info.graph_container_width!(TestKind) == 262

      assert [%PaletteTab{name: :notes, entries: {TestDocument, :entries}}] =
               Info.palette(TestKind)

      assert [%RailTab{selection: :node}, %RailTab{render: :assistant}] = Info.rail(TestKind)
      assert [%Action{run: :tidy}, %Action{run: {:op, :add_container}}] = Info.toolbar(TestKind)
      assert [%Action{primary: true, run: {:window, TestDocument}}] = Info.topbar(TestKind)
    end

    test "is a kind to Spark" do
      assert Spark.Dsl.is?(TestKind, MishkaCmsCore.Builder.Kind)
      refute Spark.Dsl.is?(TestDocument, MishkaCmsCore.Builder.Kind)
    end

    test "with only its editor section takes the defaults" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Smallest do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.smallest"
            label "Smallest"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.Smallest
      assert Info.editor_canvas!(kind) == :graph
      assert Info.editor_editing!(kind) == :shared
      assert Info.editor_views!(kind) == [:canvas]
      assert Info.palette(kind) == []

      assert Info.editor_selection_params!(kind) == [
               node: "node",
               container: "container",
               edge: "edge"
             ]

      assert Info.editor_code!(kind) |> Enum.sort() == [language: "text", write: false]
      assert Info.tree?(kind)
      refute Info.stage?(kind)
      refute Info.preview?(kind)
      refute Info.marks?(kind)
      assert Info.stage_label(kind) == :error
      assert Info.preview_label!(kind) == "Preview"
      assert Enum.all?(Info.rail(TestKind), &is_nil(&1.icon))
    end

    test "with every option of the workflow editor's second pass compiles and reads back" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Everything do
          use MishkaCmsCore.Builder.Kind

          alias MishkaCmsCore.Builder.KindTest.Full
          alias MishkaCmsCore.Builder.KindTest.Window

          editor do
            key "test.everything"
            label "Everything"
            views([:canvas, :outline, :code])
            code(language: "json", write: true)
            document(Full)
          end

          palette do
            tree false
            tab(:all, label: "All", entries: {Full, :entries})
          end

          rail do
            tab(:step, label: "Step", icon: "hero-bolt", selection: :node, render: Window)
            tab(:checks, label: "Checks", render: Window)
          end

          stage do
            publish({:window, Window})
            label({Full, :label})
            pill({Full, :pill})
            may({Full, :may?})
            locked({Full, :locked})
          end

          preview do
            form({:window, Window})
            label "Try it"
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.Everything
      assert Info.editor_code!(kind) |> Enum.sort() == [language: "json", write: true]
      refute Info.tree?(kind)
      assert [%RailTab{icon: "hero-bolt"}, %RailTab{icon: nil}] = Info.rail(kind)
      assert Info.stage?(kind)
      assert Info.stage_publish!(kind) == {:window, MishkaCmsCore.Builder.KindTest.Window}
      assert Info.stage_label!(kind) == {MishkaCmsCore.Builder.KindTest.Full, :label}
      assert Info.stage_pill!(kind) == {MishkaCmsCore.Builder.KindTest.Full, :pill}
      assert Info.stage_may!(kind) == {MishkaCmsCore.Builder.KindTest.Full, :may?}
      assert Info.stage_locked!(kind) == {MishkaCmsCore.Builder.KindTest.Full, :locked}
      assert Info.preview?(kind)
      assert Info.marks?(kind)
      assert Info.preview_form!(kind) == {:window, MishkaCmsCore.Builder.KindTest.Window}
      assert Info.preview_label!(kind) == "Try it"
    end

    test "offers the Layers tab only on a graph canvas unless it says" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Sheet do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.sheet"
            label "Sheet"
            canvas(:spreadsheet)
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end
        end
      end

      refute Info.tree?(MishkaCmsCore.Builder.KindTest.Sheet)
    end

    test "draws the frame and names its parts as it says, and the builder's way where it says nothing" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.OwnLook do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.own_look"
            label "Own look"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            edge_colours(loop: "#e0a23a")
            words(node: "step", container: "group")
          end

          chrome do
            left_width(292)
            assistant_note "It will build a test from a sentence."
            window(width: 620, radius: 20)
            narrow_notice "Open it on a wide screen."
            footer({MishkaCmsCore.Builder.KindTest.NoCode, :foot})
            dark(:tokens)
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.OwnLook
      assert Info.chrome_dark!(kind) == :tokens
      assert Info.chrome_dark!(TestKind) == :filter
      assert Info.chrome_left_width!(kind) == 292
      assert Info.chrome_assistant_note(kind) == {:ok, "It will build a test from a sentence."}

      assert Info.chrome_window!(kind) |> Keyword.take([:width, :radius]) |> Enum.sort() == [
               radius: 20,
               width: 620
             ]

      assert Info.graph_edge_colours!(kind)[:loop] == "#e0a23a"
      assert Info.graph_edge_colours!(kind)[:ok] == "#1f9d6b"

      smallest = TestKind
      assert Info.chrome_narrow_notice(kind) == {:ok, "Open it on a wide screen."}
      assert Info.chrome_narrow_notice(smallest) == :error
      assert Info.chrome_left_width!(smallest) == 320
      assert Info.chrome_assistant_note(smallest) == :error
      assert Info.chrome_window!(smallest)[:radius] == 16

      assert Info.chrome_footer(kind) == {:ok, {MishkaCmsCore.Builder.KindTest.NoCode, :foot}}
      assert Info.chrome_footer(smallest) == :error

      words = Info.graph_words!(kind)
      assert {words[:node], words[:container], words[:edge]} == {"step", "group", "connection"}
      assert Info.graph_words!(smallest)[:node] == "node"
    end

    test "names its own Audit template and UI adapter, and leaves them to the builder when it says nothing" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.OwnAudit do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.own_audit"
            label "Own audit"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          audit do
            template(MishkaCmsCore.Builder.KindTest.NoCode)
            ui_adapter(MishkaCmsCore.Builder.KindTest.Full)
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.OwnAudit
      assert Info.audit_template(kind) == {:ok, MishkaCmsCore.Builder.KindTest.NoCode}
      assert Info.audit_ui_adapter(kind) == {:ok, MishkaCmsCore.Builder.KindTest.Full}
      assert Info.audit_template(TestKind) == :error
      assert Info.audit_ui_adapter(TestKind) == :error
    end

    test "draws its arrows and lays out its cards the builder's way when it says nothing" do
      kind = TestKind
      assert Info.graph_router(kind) == :error
      assert Info.graph_layout(kind) == :error

      assert Info.graph_ports!(kind) |> Keyword.take([:sides, :anchor]) |> Enum.sort() ==
               [anchor: :header, sides: [:left, :right, :top, :bottom]]

      assert Info.graph_edge!(kind)
             |> Keyword.take([:corner, :stub, :air, :lane, :width, :ends])
             |> Enum.sort() ==
               [air: 12, corner: 6, ends: :arrow, lane: 8, stub: 16, width: 1.75]

      assert Info.graph_connect!(kind)

      assert Info.graph_snap!(kind) |> Keyword.take([:guides, :grid]) |> Enum.sort() == [
               grid: 0,
               guides: 6
             ]

      assert Info.graph_direction!(kind) == :right
    end

    test "names its own router, layout, ports, edge numbers, connect, snap and direction" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.OwnGraph do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.own_graph"
            label "Own graph"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            router(MishkaCmsCore.Builder.KindTest.OwnRouter)
            layout(MishkaCmsCore.Builder.KindTest.OwnLayout)
            ports(sides: [:left, :right], anchor: :middle)
            edge(corner: 0, stub: 24)
            connect(false)
            snap(guides: 0, grid: 18)
            direction(:down)
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.OwnGraph
      assert Info.graph_router(kind) == {:ok, MishkaCmsCore.Builder.KindTest.OwnRouter}
      assert Info.graph_layout(kind) == {:ok, MishkaCmsCore.Builder.KindTest.OwnLayout}
      assert Info.graph_ports!(kind)[:sides] == [:left, :right]
      assert Info.graph_ports!(kind)[:anchor] == :middle
      assert Info.graph_edge!(kind)[:corner] == 0
      assert Info.graph_edge!(kind)[:stub] == 24
      assert Info.graph_edge!(kind)[:lane] == 8
      refute Info.graph_connect!(kind)
      assert Info.graph_snap!(kind)[:grid] == 18
      assert Info.graph_snap!(kind)[:guides] == 0
      assert Info.graph_direction!(kind) == :down
    end

    test "names what is chosen in the address in its own words, the rest the builder's" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.OwnWords do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.own_words"
            label "Own words"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
            selection_params(node: "step", container: "group")
          end
        end
      end

      params = Info.editor_selection_params!(MishkaCmsCore.Builder.KindTest.OwnWords)
      assert params[:node] == "step"
      assert params[:container] == "group"
      assert params[:edge] == "edge"
    end
  end

  describe "the workflow editor's third pass" do
    test "places top bar actions, tints a status chip and says how the publish button looks" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Placed do
          use MishkaCmsCore.Builder.Kind

          alias MishkaCmsCore.Builder.KindTest.Full
          alias MishkaCmsCore.Builder.KindTest.Window

          editor do
            key "test.placed"
            label "Placed"
            document(Full)
          end

          topbar do
            action(:history, label: "History", icon: "hero-clock", run: {:drawer, Window})

            action(:level,
              label: {Full, :label},
              place: :status,
              tone: {Full, :tone},
              run: {:drawer, Window}
            )

            action(:rename, label: "Rename", place: :title, run: {:window, Window})
          end

          stage do
            read({Full, :label})
            state({Full, :state})
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.Placed

      assert [%Action{name: :history, place: :bar, tone: nil}] = Info.topbar_at(kind, :bar)

      assert [%Action{name: :level, tone: {MishkaCmsCore.Builder.KindTest.Full, :tone}}] =
               Info.topbar_at(kind, :status)

      assert [%Action{name: :rename}] = Info.topbar_at(kind, :title)
      assert Info.stage_state(kind) == {:ok, {MishkaCmsCore.Builder.KindTest.Full, :state}}
      assert Info.stage_state(TestKind) == :error
      assert Info.stage_read(kind) == {:ok, {MishkaCmsCore.Builder.KindTest.Full, :label}}
      assert Info.stage_read(TestKind) == :error
    end

    test "a toolbar action and a kind that says nothing keep the bar's place" do
      assert Enum.all?(Info.toolbar(TestKind), &(&1.place == :bar and is_nil(&1.tone)))
      assert Enum.all?(Info.topbar(TestKind), &(&1.place == :bar))
    end

    test "an action names its priority for a narrow bar, and says nothing by default" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Prioritised do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.prioritised"
            label "Prioritised"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          toolbar do
            action(:tidy, run: :tidy)
            action(:fit, priority: 3, run: :fit)
          end

          topbar do
            action(:history,
              label: "History",
              priority: 3,
              run: {:drawer, MishkaCmsCore.Builder.KindTest.Window}
            )
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.Prioritised

      assert [%Action{name: :tidy, priority: nil}, %Action{name: :fit, priority: 3}] =
               Info.toolbar(kind)

      assert [%Action{name: :history, priority: 3}] = Info.topbar(kind)
      assert Enum.all?(Info.toolbar(TestKind) ++ Info.topbar(TestKind), &is_nil(&1.priority))
    end

    test "refuses a priority outside 1 to 3" do
      assert_raise DslError, ~r/priority/, fn ->
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.BadPriority do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.bad_priority"
            label "Bad priority"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          toolbar do
            action(:tidy, priority: 4, run: :tidy)
          end
        end
      end
    end

    test "draws thick lines with ringed ports and tinted labels when it says" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Tinted do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.tinted"
            label "Tinted"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            edge(width: 3, ends: :dots)

            edge_colours(
              ok: [line: "#1f9d6b", fill: "#f3f8f4", border: "#bfe0cd", ink: "#177a53"],
              no: [line: "#c8546d"]
            )
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.Tinted
      assert Info.graph_edge!(kind)[:width] == 3
      assert Info.graph_edge!(kind)[:ends] == :dots

      tones = Info.edge_tones(kind)

      assert tones.ok == %{line: "#1f9d6b", fill: "#f3f8f4", border: "#bfe0cd", ink: "#177a53"}
      assert tones.no == %{line: "#c8546d", fill: "#ffffff", border: "#c8546d", ink: "#c8546d"}
      assert tones.plain == %{line: "#8a877f", fill: "#ffffff", border: "#8a877f", ink: "#8a877f"}
      assert Map.keys(tones) |> Enum.sort() == [:loop, :no, :ok, :plain]
    end

    test "draws an edge in a tone its document adds, and keeps its own tones as they are" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.MoreTones do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.more_tones"
            label "More tones"
            document(MishkaCmsCore.Builder.KindTest.Toned)
          end

          graph do
            edge_colours(ok: [line: "#1f9d6b"])
          end
        end

        defmodule Elixir.MishkaCmsCore.Builder.KindTest.PlainTones do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.plain_tones"
            label "Plain tones"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end
        end
      end

      tones = Info.edge_tones(MishkaCmsCore.Builder.KindTest.MoreTones)

      assert tones["timeout"] == %{
               line: "#0e7490",
               fill: "#ecfeff",
               border: "#0e7490",
               ink: "#0e7490"
             }

      assert tones["late"] == %{
               line: "#a16207",
               fill: "#ffffff",
               border: "#a16207",
               ink: "#a16207"
             }

      assert tones.ok.line == "#1f9d6b"
      assert tones.plain.line == "#8a877f"

      assert Info.edge_tones(MishkaCmsCore.Builder.KindTest.PlainTones) |> Map.keys() |> length() ==
               4
    end

    test "names the data keys a document holds HEEx under, and none for a document that names none" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.HeexHeld do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.heex_held"
            label "HEEx held"
            document(MishkaCmsCore.Builder.KindTest.Toned)
          end
        end

        defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoHeex do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.no_heex"
            label "No HEEx"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end
        end
      end

      assert Info.heex_fields(MishkaCmsCore.Builder.KindTest.HeexHeld) == ["template", "body"]
      assert Info.heex_fields(MishkaCmsCore.Builder.KindTest.NoHeex) == []
    end

    test "refuses a top bar place it does not know" do
      assert_raise DslError, ~r/place/, fn ->
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.NowherePlace do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.nowhere_place"
            label "Nowhere place"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          topbar do
            action(:level, place: :footer, run: {:drawer, MishkaCmsCore.Builder.KindTest.Window})
          end
        end
      end
    end

    test "puts an action in the More menu alone and keeps who sees it" do
      refute_dsl_errors do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.More do
          use MishkaCmsCore.Builder.Kind

          alias MishkaCmsCore.Builder.KindTest.Full
          alias MishkaCmsCore.Builder.KindTest.Window

          editor do
            key "test.more"
            label "More"
            document(Full)
          end

          topbar do
            action(:history, label: "History", shown: {Full, :may?}, run: {:drawer, Window})

            action(:export,
              label: "Export",
              icon: "hero-arrow-down-tray",
              place: :more,
              shown: {Full, :may?},
              run: {:window, Window}
            )
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.More

      assert [%Action{name: :export, icon: "hero-arrow-down-tray", shown: {_, :may?}}] =
               Info.topbar_at(kind, :more)

      assert [%Action{name: :history, shown: {_, :may?}}] = Info.topbar_at(kind, :bar)
      assert Info.topbar_at(kind, :status) == []
      assert Enum.all?(Info.topbar(TestKind), &is_nil(&1.shown))
    end

    test "refuses a shown that names no function of one argument" do
      error =
        assert_dsl_error %DslError{path: [:topbar, :action, :export, :shown]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoShown do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_shown"
              label "No shown"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            topbar do
              action(:export,
                place: :more,
                shown: {MishkaCmsCore.Builder.KindTest.Full, :publish},
                run: {:window, MishkaCmsCore.Builder.KindTest.Window}
              )
            end
          end
        end

      assert error.message =~ "Full.publish/1 does not exist"
    end

    test "refuses two actions in the title's place" do
      error =
        assert_dsl_error %DslError{path: [:topbar, :action]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.TwoTitles do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.two_titles"
              label "Two titles"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            topbar do
              action(:rename,
                place: :title,
                run: {:window, MishkaCmsCore.Builder.KindTest.Window}
              )

              action(:move, place: :title, run: {:window, MishkaCmsCore.Builder.KindTest.Window})
            end
          end
        end

      assert error.message =~ "only one action may take the title's place"
    end

    test "refuses a chip tone or a stage state that names no function" do
      error =
        assert_dsl_error %DslError{path: [:topbar, :action, :level, :tone]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoTone do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_tone"
              label "No tone"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            topbar do
              action(:level,
                place: :status,
                tone: {MishkaCmsCore.Builder.KindTest.Full, :nowhere},
                run: {:drawer, MishkaCmsCore.Builder.KindTest.Window}
              )
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"

      error =
        assert_dsl_error %DslError{path: [:stage, :state]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoState do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_state"
              label "No state"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              state({MishkaCmsCore.Builder.KindTest.Full, :nowhere})
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"
    end

    test "refuses a stage read that is not a function of the ctx" do
      error =
        assert_dsl_error %DslError{path: [:stage, :read]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoRead do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_read"
              label "No read"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              read({MishkaCmsCore.Builder.KindTest.Full, :nowhere})
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"
    end

    test "refuses a tone given as colours without its line" do
      assert_raise DslError, fn ->
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoLine do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.no_line"
            label "No line"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            edge_colours(ok: [fill: "#f3f8f4"])
          end
        end
      end
    end
  end

  describe "a kind the builder could not open fails to compile" do
    test "when it names no document" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoEditor do
            use MishkaCmsCore.Builder.Kind
          end
        end

      assert error.message =~ "document"
    end

    test "naming a canvas type is left to the builder's registry, read when the editor opens" do
      defmodule Elixir.MishkaCmsCore.Builder.KindTest.OwnCanvas do
        use MishkaCmsCore.Builder.Kind

        editor do
          key "test.canvas"
          label "Canvas"
          canvas(:spreadsheet)
          document(MishkaCmsCore.Builder.KindTest.NoCode)
        end
      end

      assert Info.editor_canvas!(MishkaCmsCore.Builder.KindTest.OwnCanvas) == :spreadsheet
    end

    test "when its document module does not exist" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.Missing do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.missing"
              label "Missing"
              document(MishkaCmsCore.Builder.KindTest.Nowhere)
            end
          end
        end

      assert error.message =~ "does not exist"
    end

    test "when it offers the code view and its document has no code/2" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.CodeView do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.code"
              label "Code"
              views([:canvas, :code])
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end
          end
        end

      assert error.message =~ "code/2"
    end

    test "when it has a palette and its document has no new_node/3" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.Palette do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.palette"
              label "Palette"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            palette do
              tab(:all, label: "All", entries: {MishkaCmsCore.Builder.KindTest.NoCode, :load})
            end
          end
        end

      assert error.message =~ "new_node/3"
    end

    test "when its stage opens a window that does not exist" do
      error =
        assert_dsl_error %DslError{path: [:stage, :publish]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoWindow do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_window"
              label "No window"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              publish({:window, MishkaCmsCore.Builder.KindTest.Nowhere})
            end
          end
        end

      assert error.message =~ "MishkaCmsCore.Builder.KindTest.Nowhere it opens does not exist"
    end

    test "when its stage publish is not a window" do
      assert_raise DslError, fn ->
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.NotWindow do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.not_window"
            label "Not a window"
            document(MishkaCmsCore.Builder.KindTest.Full)
          end

          stage do
            publish({:drawer, MishkaCmsCore.Builder.KindTest.Window})
          end
        end
      end
    end

    test "when its stage locked names a function that does not exist" do
      error =
        assert_dsl_error %DslError{path: [:stage, :locked]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoLocked do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_locked"
              label "No locked"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              locked({MishkaCmsCore.Builder.KindTest.Full, :nowhere})
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"
    end

    test "when its stage label names a function that does not exist" do
      error =
        assert_dsl_error %DslError{path: [:stage, :label]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoLabel do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_label"
              label "No label"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              label({MishkaCmsCore.Builder.KindTest.Full, :nowhere})
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"
    end

    test "when its stage may names a function that does not exist" do
      error =
        assert_dsl_error %DslError{path: [:stage, :may]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoMay do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_may"
              label "No may"
              document(MishkaCmsCore.Builder.KindTest.Full)
            end

            stage do
              may({MishkaCmsCore.Builder.KindTest.Full, :nowhere})
            end
          end
        end

      assert error.message =~ "Full.nowhere/1 does not exist"
    end

    test "when it writes a stage and its document has no publish/3" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoPublish do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_publish"
              label "No publish"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            stage do
              label "Publish"
            end
          end
        end

      assert error.message =~ "publish/3"
    end

    test "when its preview opens a form and its document has no preview/4" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoPreview do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_preview"
              label "No preview"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            preview do
              form({:window, MishkaCmsCore.Builder.KindTest.Window})
            end
          end
        end

      assert error.message =~ "preview/4"
    end

    test "when its code can be written and its document has no from_code/3" do
      error =
        assert_dsl_error %DslError{path: [:editor, :document]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoFromCode do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_from_code"
              label "No from code"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
              code(write: true)
            end
          end
        end

      assert error.message =~ "from_code/3"
    end

    test "when its key is a page editor section" do
      assert_dsl_error %DslError{path: [:editor, :key]} do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.PageKey do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "page"
            label "Page"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end
        end
      end
    end

    test "when its zoom runs backwards" do
      assert_dsl_error %DslError{path: [:graph, :zoom]} do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Zoom do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.zoom"
            label "Zoom"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            zoom(min: 150, max: 50)
          end
        end
      end
    end

    test "when its router does not answer the router's callbacks" do
      error =
        assert_dsl_error %DslError{path: [:graph, :router]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.BadRouter do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.bad_router"
              label "Bad router"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            graph do
              router(MishkaCmsCore.Builder.KindTest.OwnLayout)
            end
          end
        end

      assert error.message =~ "routes/2"
    end

    test "when its layout module does not exist" do
      error =
        assert_dsl_error %DslError{path: [:graph, :layout]} do
          defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoLayout do
            use MishkaCmsCore.Builder.Kind

            editor do
              key "test.no_layout"
              label "No layout"
              document(MishkaCmsCore.Builder.KindTest.NoCode)
            end

            graph do
              layout(MishkaCmsCore.Builder.KindTest.Nowhere)
            end
          end
        end

      assert error.message =~ "does not exist"
    end

    test "when its ports sit on no side" do
      assert_dsl_error %DslError{path: [:graph, :ports]} do
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.NoSides do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.no_sides"
            label "No sides"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          graph do
            ports(sides: [])
          end
        end
      end
    end

    test "when a toolbar button runs something the builder does not know" do
      assert_raise DslError, fn ->
        defmodule Elixir.MishkaCmsCore.Builder.KindTest.Run do
          use MishkaCmsCore.Builder.Kind

          editor do
            key "test.run"
            label "Run"
            document(MishkaCmsCore.Builder.KindTest.NoCode)
          end

          toolbar do
            action :launch, run: :launch_rockets
          end
        end
      end
    end
  end
end
