# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderHoldProbe do
  @moduledoc """
  Test plugin: tells the registered waiter what `builder:hold:after_change` announced. With no
  process registered as `waiter/0` it does nothing.
  """
  use MishkaInstaller.Event.Hook, event: "builder:hold:after_change"

  @waiter :builder_hold_waiter

  @doc "The name a test registers itself under to be told who holds a record now."
  @spec waiter() :: atom()
  def waiter, do: @waiter

  @impl MishkaInstaller.Event.Hook
  def call(summary) do
    case Process.whereis(@waiter) do
      nil -> :ok
      waiter -> send(waiter, {__MODULE__, summary})
    end

    {:reply, summary}
  end
end
