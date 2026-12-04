# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderAuditInsightProbe do
  @moduledoc """
  A third extension's card over the Audit's findings in the editor `"test.graph"`
  (`MishkaCmsCore.Test.Builder.TestKind`), the slot an AI's analysis takes later. It draws how
  many findings it was handed.

  Registered by the test that needs it, so a normal boot pays nothing.
  """
  use Phoenix.Component
  use MishkaInstaller.Event.Hook, event: "builder:audit:insights", initial: %{priority: 90}

  alias MishkaCmsCore.Builder.Descriptor

  @key "probe-insight"

  @doc "The key the card is registered under."
  @spec key() :: String.t()
  def key, do: @key

  @impl MishkaInstaller.Event.Hook
  def call(%{panels: panels} = payload),
    do: {:reply, %{payload | panels: panels ++ [descriptor()]}}

  def call(payload), do: {:reply, payload}

  @doc "The descriptor an extension would contribute."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, built} =
      Descriptor.builder(%{
        key: @key,
        kind: :audit_insight,
        label: "Probe insight",
        priority: 90,
        render: {__MODULE__, :card},
        editors: ["test.graph"]
      })

    built
  end

  @doc "The card drawn over the findings."
  def card(assigns) do
    ~H"""
    <div id="pb-probe-insight" class="p-3 text-[12px]">
      the probe read {length(@findings)} findings
    </div>
    """
  end
end
