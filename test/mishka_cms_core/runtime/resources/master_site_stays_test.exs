# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.MasterSiteStaysTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.Resources.Validations.MasterSiteStays` holds against the database, not
  the caller's copy: a copy read before its site was made master cannot switch off, archive,
  remove or unset the master site, and a copy read while its site was master can still change it
  once another site holds the flag.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.Site

  @stays "This is the master site. Make another site master first."

  defp set_as_master!(site) do
    site
    |> Ash.Changeset.for_update(:set_as_master, %{}, authorize?: false)
    |> Ash.update!()
  end

  defp fresh(site), do: Ash.get!(Site, site.id, action: :get_any, authorize?: false)

  defp written(stale, :permanent_destroy),
    do: Ash.destroy(stale, action: :permanent_destroy, authorize?: false)

  defp written(stale, :destroy), do: Ash.destroy(stale, action: :destroy, authorize?: false)

  defp written(stale, action),
    do: stale |> Ash.Changeset.for_update(action, %{}, authorize?: false) |> Ash.update()

  test "a copy read before its site was made master cannot take the master site away" do
    for action <- [:deactivate, :unset_as_master, :destroy, :permanent_destroy] do
      stale = create_site!(name: "Stale #{action}")
      master = set_as_master!(stale)

      assert {:error, %Ash.Error.Invalid{} = error} = written(stale, action), "#{action}"
      assert Exception.message(error) =~ @stays

      assert %Site{active: true, master: true, archived_at: nil} = fresh(master)
    end
  end

  test "an edit from a copy read before its site was made master cannot switch it off or make it API-only" do
    for {change, message} <- [
          {%{active: false}, @stays},
          {%{mode: :api_only}, "must be switched on and take web visits"}
        ] do
      stale = create_site!(name: "Stale #{inspect(change)}")
      master = set_as_master!(stale)

      assert {:error, %Ash.Error.Invalid{} = error} =
               stale
               |> Ash.Changeset.for_update(:update, change, authorize?: false)
               |> Ash.update()

      assert Exception.message(error) =~ message
      assert %Site{active: true, mode: :hybrid, master: true} = fresh(master)
    end
  end

  test "the flag never moves to a site switched off since the caller read it" do
    master = set_as_master!(create_site!(name: "Kept master"))
    stale = create_site!(name: "Switched off since")

    stale
    |> Ash.Changeset.for_update(:deactivate, %{}, authorize?: false)
    |> Ash.update!()

    assert {:error, %Ash.Error.Invalid{} = error} =
             stale
             |> Ash.Changeset.for_update(:set_as_master, %{}, authorize?: false)
             |> Ash.update()

    assert Exception.message(error) =~ "must be switched on and take web visits"
    assert fresh(master).master
    refute fresh(stale).master
  end

  test "a copy read while its site was master changes it once another site holds the flag" do
    old = set_as_master!(create_site!(name: "Old master"))
    set_as_master!(create_site!(name: "New master"))

    assert {:ok, %Site{active: false}} = written(old, :deactivate)
    refute fresh(old).active
  end
end
