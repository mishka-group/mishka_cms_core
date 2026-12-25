# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.SiteSwitcherCountProbe do
  @moduledoc """
  Test plugin on `topbar:sites`: the All sites row and every row get the menu's number of
  `"probe.sites"` (`MishkaCmsCore.Sidebar.Counts`), so a test sees when the rows are asked again.
  """
  use MishkaInstaller.Event.Hook, event: "topbar:sites"

  alias MishkaCmsCore.Sidebar.Counts

  @impl true
  def call(%{sites: sites} = data) do
    {number, _tone} = Map.get(Counts.all(), "probe.sites", {0, :plain})
    {:reply, %{data | sites: Enum.map(sites, &%{&1 | count: number}), all: %{count: number}}}
  end
end
