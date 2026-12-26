# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.SignedOutTest do
  @moduledoc """
  `"auth:account:signed_out"` (`MishkaCmsCore.Accounts.SignedOut`): each way an account is signed out
  everywhere tells plugins once, with its reason, after its tokens are revoked. `async: false`: the
  plugin registry and the probe's name are of the whole node.
  """
  use MishkaCmsCore.DataCase, async: false
  import MishkaCmsCore.Test.Factory
  import MishkaCmsCoreWeb.Test.AuthTestHelpers, only: [emailed_link: 2, link_token: 1]

  alias AshAuthentication.{Info, Strategy}
  alias MishkaCmsCore.Accounts.{AuthGate, User}
  alias MishkaCmsCore.Test.Plugins.AuthAccountSignedOut
  alias MishkaInstaller.Event.{Event, EventHandler}

  @event "auth:account:signed_out"
  @password "Password123!"
  @passwords %{password: "NewPassword456!", password_confirmation: "NewPassword456!"}

  setup do
    Process.register(self(), :__plugin_hook_probe__)

    {:ok, _} =
      Event.write(%{
        name: AuthAccountSignedOut,
        event: @event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile(@event, :start, false)
    on_exit(fn -> Event.unregister(:name, AuthAccountSignedOut, false) end)

    site = create_site!(active: true)
    %{site: site, user: register!(site.id)}
  end

  test "a person who changes their password", %{user: user} do
    update!(user, :change_password, Map.put(@passwords, :current_password, @password), user)
    told_once(user, :password_changed)
  end

  test "a reset by the emailed link", %{user: user} do
    token = user |> emailed_link(:password_reset) |> link_token()

    params =
      @passwords
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.put("reset_token", token)

    assert {:ok, %User{}} =
             User
             |> Info.strategy!(:password)
             |> Strategy.action(:reset, params, tenant: user.site_id)

    told_once(user, :password_reset)
  end

  test "a password an admin sets, and no other edit of theirs", %{site: site, user: user} do
    admin = create_user_with_permissions!(["*"], site_id: site.id)

    update!(
      user,
      :tenant_update,
      %{email: "renamed-#{System.unique_integer([:positive])}@example.com"},
      admin
    )

    refute_received {:signed_out, _payload}

    update!(user, :tenant_update, @passwords, admin)
    told_once(user, :set_by_admin)
  end

  test "an account claimed from its maker, then its first password", %{user: user} do
    claimed =
      user
      |> Ash.Changeset.for_update(:claim_unconfirmed, %{},
        tenant: user.site_id,
        authorize?: false
      )
      |> Ash.update!()

    told_once(user, :password_removed)

    update!(claimed, :set_password, @passwords, claimed)
    told_once(user, :first_password)
  end

  test "a site that closed sign-in and signs out whom it keeps out", %{site: site, user: user} do
    assert AuthGate.sign_out(user, site.id) == :ok
    told_once(user, :sign_in_closed)
  end

  test "a password that is refused tells nothing", %{user: user} do
    wrong = Map.put(@passwords, :current_password, "NotMyPassword1!")

    assert {:error, _refused} =
             user
             |> fresh()
             |> Ash.Changeset.for_update(:change_password, wrong,
               actor: user,
               tenant: user.site_id
             )
             |> Ash.update()

    refute_received {:signed_out, _payload}
  end

  # The whole payload: an address or a token in it would be one key too many.
  defp told_once(user, reason) do
    told = %{user_id: user.id, site_id: user.site_id, reason: reason}
    assert_received {:signed_out, ^told}
    refute_received {:signed_out, _payload}
  end

  defp update!(user, action, params, actor) do
    user
    |> fresh()
    |> Ash.Changeset.for_update(action, params, actor: actor, tenant: user.site_id)
    |> Ash.update!()
  end

  defp fresh(user), do: Ash.get!(User, user.id, tenant: user.site_id, authorize?: false)

  defp register!(site_id) do
    User
    |> Ash.Changeset.for_create(
      :register_with_password,
      %{
        email: "owner-#{System.unique_integer([:positive])}@example.com",
        password: @password,
        password_confirmation: @password
      },
      authorize?: false
    )
    |> Ash.Changeset.set_tenant(site_id)
    |> Ash.create!()
  end
end
