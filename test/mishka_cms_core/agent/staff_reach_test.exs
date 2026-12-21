# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.StaffReachTest do
  @moduledoc """
  The resources with no tenant that `MishkaCmsCore.Agent.CoreActions` opens to site users
  (`staff`): the activity log, a record's story, the grants of the accounts, the permissions and
  the site. Each is read as the hub reads it for a site user, with the person as actor and their
  own site as tenant, and the related records an `include` names loaded the same way: a site
  admin of one site reads only that site's rows, a master every site's, and a site user without the
  section nothing.
  """
  use MishkaCmsCore.DataCase, async: false

  require Ash.Query

  alias MishkaCmsCore.Accounts.{Permission, UserPermission}
  alias MishkaCmsCore.Activity.{ActivityEntry, RecordEntry}
  alias MishkaCmsCore.Runtime.Site

  setup do
    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      admin: create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id),
      stranger: create_user_with_permissions!(["admin:dashboard:*"], site_id: other.id),
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      plain: create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  defp read(query, actor, action \\ :read) do
    query
    |> Ash.Query.for_read(action, %{}, actor: actor, tenant: actor.site_id)
    |> Ash.read(actor: actor, tenant: actor.site_id, page: [offset: 0, limit: 100])
  end

  defp results({:ok, %{results: results}}), do: results
  defp results({:ok, results}) when is_list(results), do: results

  defp included(records, path, actor),
    do: Ash.load!(records, [path], actor: actor, tenant: actor.site_id, authorize?: true)

  test "the activity log answers a site admin only their site's rows, a master every site's",
       ctx do
    create_component!(site_id: ctx.site.id, active: true)
    create_component!(site_id: ctx.other.id, active: true)

    own = ActivityEntry |> read(ctx.admin) |> results()
    assert own != []
    assert Enum.all?(own, &(&1.site_id in [ctx.site.id, nil]))

    asked_other =
      ActivityEntry |> Ash.Query.filter(site_id == ^ctx.other.id) |> read(ctx.admin) |> results()

    refute Enum.any?(asked_other, &(&1.site_id == ctx.other.id))

    every = ActivityEntry |> read(ctx.master) |> results() |> Enum.map(& &1.site_id)
    assert ctx.site.id in every and ctx.other.id in every

    [entry | _] =
      Enum.filter(ActivityEntry |> read(ctx.master) |> results(), &(&1.site_id == ctx.other.id))

    assert [] = ActivityEntry |> Ash.Query.filter(id == ^entry.id) |> read(ctx.admin) |> results()

    assert {:error, %Ash.Error.Forbidden{}} = read(ActivityEntry, ctx.plain)
  end

  test "a record's story of another site is empty for a site admin, and read by a master", ctx do
    component = create_component!(site_id: ctx.other.id, active: true)
    story = Ash.Query.do_filter(RecordEntry, about_id: component.id)

    assert [] = story |> read(ctx.admin) |> results()

    assert [] =
             RecordEntry
             |> Ash.Query.do_filter(about_id: component.id, site_id: ctx.other.id)
             |> read(ctx.admin)
             |> results()

    assert [_ | _] = story |> read(ctx.master) |> results()
    assert [] = story |> read(ctx.plain) |> results()
  end

  test "the grants answer a site admin only their site's accounts, with the accounts included",
       ctx do
    grants = UserPermission |> read(ctx.admin) |> results()
    users = grants |> included(:user, ctx.admin) |> Enum.map(& &1.user)

    assert grants != []
    assert Enum.all?(users, &(&1.site_id == ctx.site.id))
    refute Enum.any?(grants, &(&1.user_id in [ctx.stranger.id, ctx.master.id]))

    every = UserPermission |> read(ctx.master) |> results() |> Enum.map(& &1.user_id)
    assert ctx.admin.id in every and ctx.stranger.id in every

    assert [] = UserPermission |> read(ctx.plain) |> results()
  end

  test "the permissions include only a site admin's own site's holders; a master's every holder",
       ctx do
    wildcard = Ash.Query.filter(Permission, name == "admin:dashboard:*")

    holders =
      wildcard
      |> read(ctx.admin, :tenant_read)
      |> results()
      |> included(:users, ctx.admin)
      |> Enum.flat_map(& &1.users)
      |> Enum.map(& &1.id)

    assert ctx.admin.id in holders
    refute ctx.stranger.id in holders
    refute ctx.master.id in holders

    assert {:error, %Ash.Error.Forbidden{}} =
             Permission
             |> Ash.Query.for_read(:tenant_read, %{}, actor: ctx.admin, tenant: ctx.other.id)
             |> Ash.read(actor: ctx.admin, tenant: ctx.other.id)

    every =
      wildcard
      |> read(ctx.master, :master_read)
      |> results()
      |> included(:users, ctx.master)
      |> Enum.flat_map(& &1.users)
      |> Enum.map(& &1.id)

    assert ctx.admin.id in every and ctx.stranger.id in every

    assert {:error, %Ash.Error.Forbidden{}} = read(Permission, ctx.plain, :tenant_read)
  end

  test "the site answers a site admin their own site alone, with only its accounts", ctx do
    assert [site] = Site |> read(ctx.admin, :tenant_read) |> results()
    assert site.id == ctx.site.id

    assert [] =
             Site
             |> Ash.Query.filter(id == ^ctx.other.id)
             |> read(ctx.admin, :tenant_read)
             |> results()

    accounts = [site] |> included(:users, ctx.admin) |> Enum.flat_map(& &1.users)
    assert Enum.all?(accounts, &(&1.site_id == ctx.site.id))

    every = Site |> read(ctx.master, :master_read) |> results() |> Enum.map(& &1.id)
    assert ctx.site.id in every and ctx.other.id in every

    assert {:error, %Ash.Error.Forbidden{}} = read(Site, ctx.plain, :tenant_read)
  end
end
