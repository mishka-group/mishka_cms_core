# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.SettingOwnerPlugin do
  @moduledoc """
  Test plugin on `"settings:save:check"`: it owns `site.tagline`, the way an extension owns a
  setting that changes only through its own flow. A tagline of `"refused"` is refused; any other
  tagline is routed through `switch/3`, which tells the calling process and then writes the value
  itself. Every other key is left to the core.
  """
  use MishkaInstaller.Event.Hook, event: "settings:save:check"

  alias MishkaCmsCore.Settings

  @key "site.tagline"

  @doc "The key this plugin owns."
  def key, do: @key

  @impl true
  def call(%{writes: %{@key => "refused"}} = state),
    do: {:reply, put_in(state, [:refused, @key], "changes only on the tagline page")}

  def call(%{writes: %{@key => value}} = state) do
    route = fn -> switch(state.site_id, value, state) end
    {:reply, put_in(state, [:routed, @key], route)}
  end

  def call(state), do: {:reply, state}

  @doc "The owner's own write of the tagline, telling the calling process what it was handed."
  def switch(site_id, value, state) do
    send(self(), {:routed, @key, value, Map.take(state, [:step, :site_id, :agent])})
    Settings.put(@key, "#{value} (by its owner)", site_id: site_id)
  end
end
