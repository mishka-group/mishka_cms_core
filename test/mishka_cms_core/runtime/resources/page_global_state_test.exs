# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.PageGlobalStateTest do
  @moduledoc """
  The page tests that stop a process of the node. They are not async, so no other test runs while
  the process is down; the rest of the page's tests are in the async
  `MishkaCmsCore.Runtime.Resources.PageTest`.
  """
  use MishkaCmsCore.DataCase

  alias MishkaCmsCore.Runtime.States.AssetsState

  @moduletag :unit
  @moduletag :global_state

  # The cache is not a dependency of writing a page. `AssetsState` owns its ETS table, the host app
  # restarts it like any other child, and the sibling extensions' suites never start one, so a write
  # path that cannot survive its absence turns a page save into a 500.
  test "a page save lands while the preview cache is not running" do
    site = create_site!()
    page = create_page!(site_id: site.id)

    :ok = Supervisor.terminate_child(MishkaCmsCore.TestSupervisor, AssetsState)
    on_exit(fn -> Supervisor.restart_child(MishkaCmsCore.TestSupervisor, AssetsState) end)

    saved =
      page
      |> Ash.Changeset.for_update(:update, %{description: "No cache"}, tenant: site.id)
      |> Ash.update!(authorize?: false)

    assert saved.description == "No cache"
  end
end
