# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderKindViewProbe do
  @moduledoc """
  A third extension's view in an editor kind's view switch, beside Canvas, Outline and Code: it
  names the editor `"test.graph"` (`MishkaCmsCore.Test.Builder.TestKind`) and so stays out of the page
  editor. One of the three probes of an editor kind's frame, with
  `MishkaCmsCore.Test.Plugins.BuilderKindSheetTabProbe` and
  `MishkaCmsCore.Test.Plugins.BuilderKindContextActionProbe`.

  Registered by the test that needs it, so a normal boot pays nothing.
  """
  use Phoenix.Component
  use MishkaInstaller.Event.Hook, event: "builder:views", initial: %{priority: 90}

  alias MishkaCmsCore.Builder.Descriptor

  @key "probe-view"

  @doc "The key the view is registered under, its name in `?view=`."
  @spec key() :: String.t()
  def key, do: @key

  @impl MishkaInstaller.Event.Hook
  def call(%{views: views} = payload), do: {:reply, %{payload | views: views ++ [descriptor()]}}
  def call(payload), do: {:reply, payload}

  @doc "The descriptor an extension would contribute."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, built} =
      Descriptor.builder(%{
        key: @key,
        kind: :view,
        label: "Timeline",
        icon: "hero-clock",
        priority: 90,
        render: {__MODULE__, :body},
        editors: ["test.graph"]
      })

    built
  end

  @doc "What the view draws in place of the canvas."
  def body(assigns) do
    ~H"""
    <div id="pb-probe-view-body" class="p-3 text-[12px]">the probe view drew</div>
    """
  end
end
