# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderAuditFixProbe do
  @moduledoc """
  A third extension's fix on another's finding kind: "Fix with a probe" on the `answers` rule of
  the editor `"test.graph"` (`MishkaCmsCore.Test.Builder.TestKind`), the way an AI extension
  adds "Fix with AI" to any row. Its `run` makes no op and says what it was pressed on.

  Registered by the test that needs it, so a normal boot pays nothing.
  """
  use MishkaInstaller.Event.Hook, event: "builder:audit:fixes", initial: %{priority: 90}

  alias MishkaCmsCore.Builder.Descriptor

  @key "probe-fix"

  @doc "The key the fix is registered under."
  @spec key() :: String.t()
  def key, do: @key

  @impl MishkaInstaller.Event.Hook
  def call(%{fixes: fixes} = payload), do: {:reply, %{payload | fixes: fixes ++ [descriptor()]}}
  def call(payload), do: {:reply, payload}

  @doc "The descriptor an extension would contribute."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, built} =
      Descriptor.builder(%{
        key: @key,
        kind: :audit_fix,
        label: "Fix with a probe",
        priority: 90,
        run: {__MODULE__, :run},
        config: %{rules: ["answers"]},
        editors: ["test.graph"]
      })

    built
  end

  @doc "Runs the fix: no op, one undo step named after the targets."
  @spec run(map()) :: {:ops, [map()], String.t()}
  def run(%{rule: rule, targets: targets}),
    do: {:ops, [], "Probed #{rule} on #{length(targets)}"}
end
