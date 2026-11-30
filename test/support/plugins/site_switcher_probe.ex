# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.SiteSwitcherProbe do
  @moduledoc """
  Test plugin on `topbar:sites`: every row it is handed gets the line "decorated <name>" and the
  count 7, and the All sites row the total 42, so a test sees which rows went through the event.
  """
  use MishkaInstaller.Event.Hook, event: "topbar:sites"

  @impl true
  def call(%{sites: sites} = data) do
    rows = Enum.map(sites, &%{&1 | sub: "decorated " <> &1.name, count: 7})
    {:reply, %{data | sites: rows, all: %{count: 42}}}
  end
end
