# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.KindRegistryTest do
  @moduledoc """
  An extension adds an editor to the builder on `builder:kinds`, and a registry entry says which
  editors it shows in. What the page editor collected before an editor kind existed it still
  collects: a plugin written for pages stays in the page editor and out of a kind's.
  """
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Builder.Descriptor
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Builder.Kind
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCore.Test.Builder.TestKind
  alias MishkaCmsCore.Test.Plugins.BuilderCanvasPlugin
  alias MishkaCmsCore.Test.Plugins.BuilderHoldProbe
  alias MishkaCmsCore.Test.Plugins.BuilderKindPlugin
  alias MishkaCmsCore.Test.Plugins.BuilderRailProbe
  alias MishkaInstaller.Event.{Event, EventHandler}

  @moduletag :unit

  defp register!(plugin, event) do
    {:ok, _} =
      Event.write(%{name: plugin, event: event, extension: :mishka_installer, status: :started})

    :ok = EventHandler.do_compile(event, :start, false)
    on_exit(fn -> Event.unregister(:name, plugin, false) end)
  end

  defp rail(key, attrs \\ %{}) do
    {:ok, descriptor} = Descriptor.builder(Map.merge(%{key: key, kind: :rail_tab}, attrs))
    descriptor
  end

  describe "builder:kinds" do
    test "with no plugin the builder has no editor kind" do
      assert Kind.all() == []
      assert Kind.fetch("test.graph") == :error
    end

    test "a plugin adds its kind, found by its key" do
      register!(BuilderKindPlugin, "builder:kinds")

      assert Kind.all() == [TestKind]
      assert Kind.fetch("test.graph") == {:ok, TestKind}
      assert Kind.fetch("page") == :error
    end

    test "a kind opens for an admin holding one of its permissions, and for nobody signed out" do
      assert Kind.allowed?(TestKind, %{permissions: [%{name: "admin:dashboard:test"}]})
      assert Kind.allowed?(TestKind, %{permissions: [%{name: "*"}]})
      refute Kind.allowed?(TestKind, %{permissions: [%{name: "admin:dashboard:blog"}]})
      refute Kind.allowed?(TestKind, nil)
    end
  end

  describe "builder:canvases" do
    test "a plugin adds a canvas type after the builder's own, and cannot take one's key" do
      {:ok, graph} = Descriptor.builder(%{key: "graph", kind: :canvas, run: __MODULE__})
      assert Events.collect(:canvases, [graph]) == [graph]

      register!(BuilderCanvasPlugin, "builder:canvases")

      assert Events.collect(:canvases, [graph]) == [graph, BuilderCanvasPlugin.descriptor()]

      {:ok, taken} = Descriptor.builder(%{key: "sheet", kind: :canvas, run: __MODULE__})
      assert Events.collect(:canvases, [taken]) == [taken]
    end
  end

  describe "builder:hold:after_change" do
    test "is announced with who holds the record now" do
      register!(BuilderHoldProbe, "builder:hold:after_change")
      Process.register(self(), BuilderHoldProbe.waiter())

      summary = %{
        section: "test.graph",
        resource_id: "wf-1",
        site_id: nil,
        holder_id: "user-2",
        previous_id: "user-1",
        reason: :handed
      }

      assert Events.hold_changed(summary) == :ok
      assert_receive {BuilderHoldProbe, ^summary}
    end
  end

  describe "a registry entry's editors" do
    test "are the page editor's sections unless it names others" do
      assert Enum.sort(rail("layers").editors) == Enum.sort(Section.names())

      for section <- Section.names(), do: assert(Descriptor.for_editor?(rail("layers"), section))
      refute Descriptor.for_editor?(rail("layers"), "test.graph")

      workflow = rail("step", %{editors: ["test.graph"]})
      assert Descriptor.for_editor?(workflow, "test.graph")
      refute Descriptor.for_editor?(workflow, "page")
    end

    test "an entry built by hand with no editors stays in the page editor" do
      assert Descriptor.for_editor?(%{key: "by-hand"}, "page")
      refute Descriptor.for_editor?(%{key: "by-hand"}, "test.graph")
    end

    test "a page plugin's rail is collected as before, and kept to the page editor" do
      seed = [rail("layers", %{priority: 10}), rail("audit", %{priority: 30})]
      before = Events.collect(:rails, seed)

      register!(BuilderRailProbe, "builder:rails")
      collected = Events.collect(:rails, seed)

      assert collected == before ++ [BuilderRailProbe.descriptor()]
      assert Descriptor.for_editor(collected, "page") == collected
      assert Descriptor.for_editor(collected, "test.graph") == []
    end
  end
end
