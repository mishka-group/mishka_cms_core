# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Builder.DescriptorTest do
  @moduledoc """
  The entries an editor kind's frame and the Audit take: a view, a sheet tab, a context action, an
  audit fix and an audit insight are descriptors like every other registry's, and show only in the
  editors they name.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Builder.Descriptor

  @moduletag :unit

  @entries [
    %{key: "timeline", kind: :view, label: "Timeline", icon: "hero-clock", render: __MODULE__},
    %{key: "notes", kind: :sheet_tab, label: "Notes", render: __MODULE__},
    %{
      key: "explain",
      kind: :context_action,
      label: "Explain it",
      run: {__MODULE__, :run},
      config: %{on: [:node]}
    },
    %{
      key: "fix-with-ai",
      kind: :audit_fix,
      label: "Fix with AI",
      run: {__MODULE__, :run},
      config: %{rules: ["answers"]}
    },
    %{key: "analysis", kind: :audit_insight, label: "Analysis", render: {__MODULE__, :card}}
  ]

  test "a view, a sheet tab, a context action, an audit fix and an audit insight build" do
    for entry <- @entries do
      assert {:ok, %{kind: kind}} = Descriptor.builder(Map.put(entry, :editors, ["x.kind"]))
      assert kind == entry.kind
      assert kind in Descriptor.kinds()
    end
  end

  test "each shows in the editor it names and not in the page editor" do
    built =
      for entry <- @entries do
        {:ok, descriptor} = Descriptor.builder(Map.put(entry, :editors, ["x.kind"]))
        descriptor
      end

    assert Descriptor.for_editor(built, "x.kind") == built
    assert Descriptor.for_editor(built, "page") == []
  end

  test "one that names no editor shows in the page editor alone" do
    {:ok, view} = Descriptor.builder(hd(@entries))

    assert Descriptor.for_editor?(view, "page")
    refute Descriptor.for_editor?(view, "x.kind")
  end

  test "a kind no registry takes is refused" do
    assert {:error, _errors} = Descriptor.builder(%{key: "x", kind: :menu_item})
  end
end
