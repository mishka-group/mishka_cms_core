# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderKindContextActionProbe do
  @moduledoc """
  A third extension's item in an editor kind's context menu, on a card and a step only: it names
  the editor `"test.graph"` (`MishkaCmsCore.Test.Builder.TestKind`) and so stays out of the page
  editor. One of the three probes of an editor kind's frame
  (`MishkaCmsCore.Test.Plugins.BuilderKindViewProbe`).

  Its `run/1` tells the process registered as `waiter/0`, when there is one, what it was called
  with, and answers no change but a label, so a test can see the press reach it.

  Registered by the test that needs it, so a normal boot pays nothing.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 90}

  alias MishkaCmsCore.Builder.Descriptor

  @key "probe-explain"
  @waiter :builder_kind_context_action_waiter

  @doc "The key the item is registered under, `ctx` `{action: key}`."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The name a test registers itself under to be told the item ran."
  @spec waiter() :: atom()
  def waiter, do: @waiter

  @impl MishkaInstaller.Event.Hook
  def call(%{actions: actions} = payload),
    do: {:reply, %{payload | actions: actions ++ [descriptor()]}}

  def call(payload), do: {:reply, payload}

  @doc "The descriptor an extension would contribute."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, built} =
      Descriptor.builder(%{
        key: @key,
        kind: :context_action,
        label: "Explain it",
        icon: "hero-light-bulb",
        priority: 90,
        run: {__MODULE__, :run},
        config: %{on: [:node, :container]},
        editors: ["test.graph"]
      })

    built
  end

  @doc "What the item does when pressed: `{:ops, [], label}`, no change made."
  @spec run(map()) :: {:ops, [], String.t()}
  def run(%{target: target} = call) do
    case Process.whereis(@waiter) do
      nil -> :ok
      waiter -> send(waiter, {__MODULE__, call})
    end

    label = "Explained #{inspect(target)}"
    {:ops, [], label}
  end
end
