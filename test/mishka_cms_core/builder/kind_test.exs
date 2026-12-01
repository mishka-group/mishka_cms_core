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
    end

    test "draws the frame as it says, and the builder's way where it says nothing" do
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
          end

          chrome do
            library_width(292)
            window(width: 620, radius: 20)
            narrow_notice "Open it on a wide screen."
          end
        end
      end

      kind = MishkaCmsCore.Builder.KindTest.OwnLook
      assert Info.chrome_library_width!(kind) == 292

      assert Info.chrome_window!(kind) |> Keyword.take([:width, :radius]) |> Enum.sort() == [
               radius: 20,
               width: 620
             ]

      assert Info.graph_edge_colours!(kind)[:loop] == "#e0a23a"
      assert Info.graph_edge_colours!(kind)[:ok] == "#1f9d6b"

      smallest = TestKind
      assert Info.chrome_narrow_notice(kind) == {:ok, "Open it on a wide screen."}
      assert Info.chrome_narrow_notice(smallest) == :error
      assert Info.chrome_library_width!(smallest) == 248
      assert Info.chrome_window!(smallest)[:radius] == 16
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
