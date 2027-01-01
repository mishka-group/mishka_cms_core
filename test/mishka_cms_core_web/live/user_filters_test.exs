# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.UserFiltersTest do
  @moduledoc """
  The Users table opened at an address that names a permission and a site: who holds the permission or
  a wildcard above it, on that site or, as "Global", among the masters.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.Permission
  alias MishkaCmsCore.Runtime.States.SiteState

  require Ash.Query

  @users "/admin/dashboard/account/users"
  @blog "admin:dashboard:blog:*"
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

    {:ok,
     conn: conn,
     site: site,
     other: other,
     blogger: user!(site, [@blog]),
     full: user!(site, ["*", "admin:dashboard:user"]),
     post: user!(site, ["admin:dashboard:blog:post"]),
     nobody: user!(site, []),
     away: user!(other, ["admin:dashboard:*"]),
     master: user!(nil, ["admin:*"]),
     reader: user!(nil, ["admin:dashboard:user"])}
  end

  test "a permission finds who holds it or a wildcard above it, on every site", ctx do
    shown = [:blogger, :full, :away, :master]
    assert shown(ctx, ctx.reader, users_filter_holds: id(@blog)) == Enum.sort(shown)
  end

  test "with a site only its people, and with Global only the masters", ctx do
    on = fn site -> [users_filter_holds: id(@blog), users_filter_site_id: site] end

    assert shown(ctx, ctx.reader, on.(ctx.site.id)) == [:blogger, :full]
    assert shown(ctx, ctx.reader, on.(ctx.other.id)) == [:away]
    assert shown(ctx, ctx.reader, on.("__nil__")) == [:master]
    assert shown(ctx, ctx.reader, on.("__nil__," <> ctx.other.id)) == [:away, :master]
    assert shown(ctx, ctx.reader, users_filter_site_id: "__nil__") == [:master, :reader]
  end

  test "a site's admin sees its own people alone, whatever the address says", ctx do
    for site <- ["__nil__", ctx.other.id] do
      query = [users_filter_holds: id(@blog), users_filter_site_id: site]
      assert shown(ctx, ctx.full, query) == [:blogger, :full]
    end
  end

  test "an id of no permission finds nobody", ctx do
    assert shown(ctx, ctx.reader, users_filter_holds: Ash.UUIDv7.generate()) == []
  end

  defp id(name),
    do:
      Permission
      |> Ash.Query.filter(name == ^name)
      |> Ash.read_one!(authorize?: false)
      |> Map.fetch!(:id)

  defp user!(site, permissions) do
    create_user_with_permissions!(permissions,
      site_id: site && site.id,
      password: @password,
      password_confirmation: @password
    )
  end

  # The people of the context whose row the table shows, by name.
  defp shown(ctx, reader, query) do
    {:ok, view, _html} =
      ctx.conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(reader.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(reader)
      |> live(@users <> "?" <> URI.encode_query(query))

    render_async(view)

    for name <- [:away, :blogger, :full, :master, :nobody, :post, :reader],
        has_element?(view, "#users-table_users-#{ctx[name].id}"),
        do: name
  end
end
