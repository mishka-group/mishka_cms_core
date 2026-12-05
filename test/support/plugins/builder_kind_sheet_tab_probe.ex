# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderKindSheetTabProbe do
  @moduledoc """
  A third extension's tab in an editor kind's History sheet, beside History: it names the editor
  `"test.graph"` (`MishkaCmsCore.Test.Builder.TestKind`) and so stays out of the page editor. One of
  the three probes of an editor kind's frame (`MishkaCmsCore.Test.Plugins.BuilderKindViewProbe`).

  Registered by the test that needs it, so a normal boot pays nothing.
  """
  use Phoenix.LiveComponent
  use MishkaInstaller.Event.Hook, event: "builder:sheet:tabs", initial: %{priority: 90}

  alias MishkaCmsCore.Builder.Descriptor

  @key "probe-tab"

  @doc "The key the tab is registered under, `open_sheet` `{tab: key}`."
  @spec key() :: String.t()
  def key, do: @key

  @impl MishkaInstaller.Event.Hook
  def call(%{tabs: tabs} = payload), do: {:reply, %{payload | tabs: tabs ++ [descriptor()]}}
  def call(payload), do: {:reply, payload}

  @doc "The descriptor an extension would contribute."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, built} =
      Descriptor.builder(%{
        key: @key,
        kind: :sheet_tab,
        label: "Notes",
        icon: "hero-pencil-square",
        priority: 90,
        render: __MODULE__,
        editors: ["test.graph"]
      })

    built
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div id="pb-probe-tab-body" class="p-3 text-[12px]">the probe tab drew</div>
    """
  end
end
