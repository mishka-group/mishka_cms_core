# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.UserInviteTest do
  @moduledoc """
  `User :invite` and its master twin: an account made with no password, whose owner is emailed the
  link that sets one, so no password ever passes through whoever made it. A site admin invites on
  their own site only, a master on any site, and granting permissions with it takes the permission
  area, as a create does. The core's agent actions serve it in place of the creates that take a
  password.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCoreWeb.Test.AuthTestHelpers, only: [link_token: 1, received_link: 2]

  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Mail.Delivery

  require Ash.Query

  setup do
    site = create_site!()

    %{
      site: site,
      other: create_site!(),
      admin: create_user_with_permissions!(["admin:dashboard:user"], site_id: site.id),
      granter:
        create_user_with_permissions!(
          ["admin:dashboard:user", "admin:dashboard:permission", "admin:dashboard:blog:*"],
          site_id: site.id
        ),
      master: create_user_with_permissions!(["admin:dashboard:user"]),
      nobody: create_user_with_permissions!([], site_id: site.id)
    }
  end

  defp invite(params, opts) do
    User
    |> Ash.Changeset.for_create(:invite, params, opts)
    |> Ash.create()
  end

  defp master_invite(params, actor) do
    User
    |> Ash.Changeset.for_create(:master_invite, params, actor: actor)
    |> Ash.create()
  end

  defp purposes(email) do
    Delivery
    |> Ash.Query.filter(recipient == ^email)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.purpose)
  end

  test "a site admin invites on their own site: no password, and only the link that sets one",
       ctx do
    email = unique_email("invited")

    assert {:ok, user} =
             invite(%{email: email, name: "Invited"}, actor: ctx.admin, tenant: ctx.site.id)

    stored = Ash.get!(User, user.id, authorize?: false, tenant: ctx.site.id)
    assert stored.site_id == ctx.site.id
    assert is_nil(stored.hashed_password) and is_nil(stored.confirmed_at)
    assert purposes(email) == ["password_reset"]
  end

  test "the link sets the account's first password and confirms its address", ctx do
    {:ok, user} = invite(%{email: unique_email("linked")}, actor: ctx.admin, tenant: ctx.site.id)
    token = user.email |> received_link(:password_reset) |> link_token()

    assert {:ok, reset} =
             user
             |> Ash.Changeset.for_update(
               :reset_password_with_token,
               %{reset_token: token, password: "Chosen123!", password_confirmation: "Chosen123!"},
               tenant: ctx.site.id
             )
             |> Ash.update()

    assert reset.hashed_password && reset.confirmed_at
  end

  test "a site admin is refused another site, and a user without the user area is refused", ctx do
    assert {:error, %Ash.Error.Forbidden{}} =
             invite(%{email: unique_email("other")}, actor: ctx.admin, tenant: ctx.other.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             invite(%{email: unique_email("nobody")}, actor: ctx.nobody, tenant: ctx.site.id)

    assert {:error, _refused} = master_invite(%{email: unique_email("twin")}, ctx.admin)
  end

  test "granting permissions with an invite takes the permission area, within what the actor holds",
       ctx do
    permission = named_permission!("admin:dashboard:blog:post")

    assert {:error, %Ash.Error.Forbidden{}} =
             invite(%{email: unique_email("granted"), permission_ids: [permission.id]},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert {:ok, user} =
             invite(%{email: unique_email("granted"), permission_ids: [permission.id]},
               actor: ctx.granter,
               tenant: ctx.site.id
             )

    loaded = Ash.load!(user, [permissions: [:name]], authorize?: false, tenant: ctx.site.id)
    assert Enum.map(loaded.permissions, & &1.name) == ["admin:dashboard:blog:post"]
  end

  test "a master invites on any site with the twin", ctx do
    email = unique_email("master-invited")

    assert {:ok, user} = master_invite(%{email: email, site_id: ctx.other.id}, ctx.master)
    assert user.site_id == ctx.other.id
    assert purposes(email) == ["password_reset"]
  end

  test "the agent is served invite, asked first, and never a create that takes a password" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{action: :invite, master_action: :master_invite, rule: :ask} =
             maps["accounts:user:invite"]

    refute Map.has_key?(maps, "accounts:user:create")
    refute Map.has_key?(maps, "accounts:user:tenant_create")
  end
end
