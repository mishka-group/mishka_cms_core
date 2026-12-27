# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.UserSearchTest do
  @moduledoc """
  The Users table's search finds an account by the words of its name or address in any order, and
  among the accounts its reader may read alone.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.States.SiteState

  @users "/admin/dashboard/account/users"
  @password "Password123!"

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    :persistent_term.put(:mishka_installed, true)
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    other = create_site!(active: true)
    named = create_user!(site_id: site.id)

    {:ok,
     conn: conn,
     named: Ash.Seed.update!(named, %{name: "Lena Marie Fischer"}),
     unnamed: create_user!(site_id: site.id, email: "jonas-weber.desk@example.com"),
     stranger: create_user!(site_id: other.id, email: "lena-fischer.shop@example.com"),
     master: reader!(nil, ["admin:dashboard:*"], "lena-fischer.master@example.com"),
     admin: reader!(site, ["admin:dashboard:user"], "keeper@example.com")}
  end

  test "each word is looked for in the name and the address, in any order", ctx do
    view = open(ctx.conn, ctx.admin)

    for {text, found} <- [
          {"lena fischer", ctx.named},
          {"  FISCHER   lena ", ctx.named},
          {"weber jonas", ctx.unnamed},
          {"jonas-weber.desk@example.com", ctx.unnamed}
        ] do
      search(view, text)
      for user <- [ctx.named, ctx.unnamed], do: assert(row?(view, user) == (user.id == found.id))
    end

    search(view, "lena weber")
    for user <- [ctx.named, ctx.unnamed], do: refute(row?(view, user))

    search(view, "")
    for user <- [ctx.named, ctx.unnamed], do: assert(row?(view, user))
  end

  test "an address finds nobody the reader may not read", ctx do
    view = open(ctx.conn, ctx.admin)
    search(view, "lena fischer")
    assert row?(view, ctx.named)
    for user <- [ctx.stranger, ctx.master], do: refute(row?(view, user))

    search(view, to_string(ctx.master.email))
    for user <- [ctx.named, ctx.stranger, ctx.master], do: refute(row?(view, user))

    view = open(ctx.conn, ctx.master)
    search(view, "fischer lena")
    for user <- [ctx.named, ctx.stranger, ctx.master], do: assert(row?(view, user))
  end

  defp search(view, text) do
    view |> element("form[phx-change=filter]") |> render_change(%{"search" => text})
    render_async(view)
  end

  defp row?(view, user), do: has_element?(view, "#users-table_users-#{user.id}")

  defp reader!(site, permissions, email) do
    create_user_with_permissions!(permissions,
      site_id: site && site.id,
      email: email,
      password: @password,
      password_confirmation: @password
    )
  end

  defp open(conn, user) do
    {:ok, view, _html} =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(user.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(@users)

    render_async(view)
    view
  end
end
