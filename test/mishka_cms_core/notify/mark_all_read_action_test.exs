# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Notify.MarkAllReadActionTest do
  @moduledoc """
  `MishkaCmsCore.Notify.Notification`'s `:mark_all_read`, the bell's and the inbox's Mark all read
  as an action an agent runs: it marks only the reader's own notifications read, for a site admin
  and a master alike, and is refused with no reader.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification

  defp unread(user) do
    Notification
    |> Ash.Query.for_read(:unread_count)
    |> Ash.count!(actor: user, tenant: user.site_id)
  end

  defp mark_all_read(actor, tenant) do
    Notification
    |> Ash.ActionInput.for_action(:mark_all_read, %{}, actor: actor, tenant: tenant)
    |> Ash.run_action()
  end

  test "marks only the reader's own notifications read, a site admin's and a master's" do
    site = create_site!()
    admin = create_user!(site_id: site.id)
    colleague = create_user!(site_id: site.id)
    master = create_user!()

    for user <- [admin, colleague, master],
        i <- 1..3,
        do: Notify.deliver({:user, user.id}, %{type: "test:x", title: "n#{i}"})

    assert {:ok, true} = mark_all_read(admin, site.id)
    assert unread(admin) == 0
    assert unread(colleague) == 3

    assert {:ok, true} = mark_all_read(master, nil)
    assert unread(master) == 0
    assert unread(colleague) == 3
  end

  test "is refused with no reader" do
    assert {:error, %Ash.Error.Forbidden{}} = mark_all_read(nil, nil)
  end

  test "an agent is served it with no question asked" do
    map =
      Enum.find(Actions.actions(CoreActions), &(&1.name == "notify:notification:mark_all_read"))

    assert %{open_to: :staff, rule: nil, action: :mark_all_read, type: :update} = map
  end
end
