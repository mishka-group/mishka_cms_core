# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.SiteSwitcherSearchProbe do
  @moduledoc """
  Test plugin on `topbar:sites:search`: the query "store-line" matches the sites whose id the test
  left in `:persistent_term` under this module, as a store would match its own line for each site;
  it also answers an id that is no active site, which the switcher must leave out.
  """
  use MishkaInstaller.Event.Hook, event: "topbar:sites:search"

  @impl true
  def call(%{query: "store-line", site_ids: ids} = data) do
    matched = :persistent_term.get(__MODULE__, [])
    {:reply, %{data | site_ids: ids ++ matched ++ ["no-such-site-id"]}}
  end

  def call(data), do: {:reply, data}
end
