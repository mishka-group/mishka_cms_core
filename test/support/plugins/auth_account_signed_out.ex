# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.AuthAccountSignedOut do
  @moduledoc """
  Test plugin for `auth:account:signed_out`: hands its payload to the `:__plugin_hook_probe__` process.
  """
  use MishkaInstaller.Event.Hook, event: "auth:account:signed_out"

  @impl true
  def call(data, _meta) do
    if pid = Process.whereis(:__plugin_hook_probe__), do: send(pid, {:signed_out, data})
    {:reply, data}
  end
end
