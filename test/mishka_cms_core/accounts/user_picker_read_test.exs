# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.UserPickerReadTest do
  @moduledoc """
  `:picker_read` reads a site's accounts and the masters' in one query whatever tenant the picker
  passes, so a picker scoped to a site can still offer and name a master.
  """
  use MishkaCmsCore.DataCase, async: true

  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.Accounts.User

  test "a site's tenant still reads the masters, and the picker's filter says whose it offers" do
    site = create_site!()
    mate = create_user!(site_id: site.id, email: "mate@site.test")
    master = create_user!(email: "chief@example.com")
    stranger = create_user!(site_id: create_site!().id, email: "stranger@else.test")
    ids = [mate.id, master.id, stranger.id]

    by_tenant =
      User
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(tenant: site.id, authorize?: false)
      |> Enum.map(& &1.id)

    assert by_tenant == [mate.id]

    picked =
      User
      |> Ash.Query.for_read(:picker_read)
      |> Ash.Query.filter(id in ^ids and (site_id == ^site.id or is_nil(site_id)))
      |> Ash.read!(tenant: site.id, authorize?: false, page: false)
      |> Enum.map(& &1.id)
      |> Enum.sort()

    assert picked == Enum.sort([mate.id, master.id])
  end
end
