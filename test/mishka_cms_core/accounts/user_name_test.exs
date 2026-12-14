# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.UserNameTest do
  @moduledoc """
  The optional name an account carries, which pages show instead of a name read from its email.

  A site's admin and a master set it through the admin form's actions, an empty name clears it, and
  it is as private as the email: an account reached through another resource shows it to its owner
  and to admins only.
  """
  use MishkaCmsCore.DataCase, async: true
  alias MishkaCmsCore.Accounts.User

  require Ash.Query

  setup do
    site = create_site!()

    {:ok,
     site: site,
     admin: create_user_with_permissions!(["admin:dashboard:user"], site_id: site.id),
     user: create_user!(site_id: site.id),
     master: create_user_with_permissions!(["*"])}
  end

  defp stored(id) do
    {:ok, user} = Ash.get(User, id, action: :master_get, authorize?: false)
    user
  end

  defp tenant_update(user, admin, params) do
    user
    |> Ash.Changeset.for_update(:tenant_update, params, actor: admin, tenant: user.site_id)
    |> Ash.update()
  end

  defp through_relationship(user, actor) do
    User
    |> Ash.Query.for_read(:related, %{}, actor: actor)
    |> Ash.Query.set_context(%{
      accessing_from: %{source: MishkaCmsCore.Notify.Notification, name: :actor},
      shared: %{admin_surface: :dashboard}
    })
    |> Ash.Query.filter(id == ^user.id)
    |> Ash.read_one!(actor: actor, tenant: user.site_id)
  end

  describe "an account made without a name" do
    test "has none", %{user: user} do
      assert stored(user.id).name == nil
    end
  end

  describe "a site's admin" do
    test "sets the name of an account of its site", %{user: user, admin: admin} do
      assert {:ok, updated} = tenant_update(user, admin, %{name: "Lena Fischer"})

      assert updated.name == "Lena Fischer"
      assert stored(user.id).name == "Lena Fischer"
    end

    test "keeps the name as plain text, trimmed", %{user: user, admin: admin} do
      assert {:ok, _named} = tenant_update(user, admin, %{name: "  <b>Lena Fischer</b> "})
      assert stored(user.id).name == "Lena Fischer"
    end

    test "clears it with an empty name", %{user: user, admin: admin} do
      {:ok, named} = tenant_update(user, admin, %{name: "Lena Fischer"})

      assert {:ok, cleared} = tenant_update(named, admin, %{name: ""})
      assert cleared.name == nil
      assert stored(user.id).name == nil
    end

    test "leaves it as it is when the update does not name it", %{user: user, admin: admin} do
      {:ok, named} = tenant_update(user, admin, %{name: "Lena Fischer"})

      assert {:ok, _same} = tenant_update(named, admin, %{email: unique_email("kept")})
      assert stored(user.id).name == "Lena Fischer"
    end

    test "cannot set a name longer than 120 characters", %{user: user, admin: admin} do
      assert {:error, %Ash.Error.Invalid{}} =
               tenant_update(user, admin, %{name: String.duplicate("a", 121)})

      assert stored(user.id).name == nil
    end

    test "creates an account with a name", %{site: site, admin: admin} do
      assert {:ok, created} =
               User
               |> Ash.Changeset.for_create(
                 :tenant_create,
                 %{
                   email: unique_email("named"),
                   name: "Jonas",
                   password: "Password123!",
                   password_confirmation: "Password123!"
                 },
                 actor: admin,
                 tenant: site.id
               )
               |> Ash.create()

      assert stored(created.id).name == "Jonas"
    end
  end

  describe "a master" do
    test "sets a name through the admin form's update", %{user: user, master: master} do
      assert {:ok, updated} =
               stored(user.id)
               |> Ash.Changeset.for_update(:master_form_update, %{name: "Lena Fischer"},
                 actor: master
               )
               |> Ash.update()

      assert updated.name == "Lena Fischer"
    end

    test "sets and clears it through master_update", %{user: user, master: master} do
      assert {:ok, named} =
               User
               |> Ash.ActionInput.for_action(:master_update, %{id: user.id, name: "Jonas"},
                 actor: master
               )
               |> Ash.run_action()

      assert named.name == "Jonas"

      assert {:ok, cleared} =
               User
               |> Ash.ActionInput.for_action(:master_update, %{id: user.id, name: ""},
                 actor: master
               )
               |> Ash.run_action()

      assert cleared.name == nil
    end
  end

  describe "an account reached through another resource" do
    setup %{user: user, admin: admin} do
      {:ok, _named} = tenant_update(user, admin, %{name: "Lena Fischer"})
      :ok
    end

    test "shows its name to its owner", %{user: user} do
      assert through_relationship(user, user).name == "Lena Fischer"
    end

    test "shows its name to an admin holding the user area", %{user: user, admin: admin} do
      assert through_relationship(user, admin).name == "Lena Fischer"
    end

    test "withholds its name from a visitor and from another user", %{user: user, site: site} do
      other = create_user_with_permissions!(["probe:role"], site_id: site.id)

      assert %Ash.ForbiddenField{} = through_relationship(user, nil).name
      assert %Ash.ForbiddenField{} = through_relationship(user, other).name
    end
  end
end
