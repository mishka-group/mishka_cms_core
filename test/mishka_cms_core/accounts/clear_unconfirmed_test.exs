# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.ClearUnconfirmedTest do
  @moduledoc """
  `User.clear_unconfirmed` hands an account nobody confirmed back to the owner of its address: the
  password, the authenticator and every session go, and the account stays unconfirmed. Only system
  code runs it, and a confirmed account is refused.
  """
  use MishkaCmsCore.DataCase, async: true
  import MishkaCmsCore.Test.Factory

  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias MishkaCmsCore.Accounts.{LiveSockets, Token, User}

  @password "Password123!"

  setup do
    site = create_site!(active: true)
    %{site: site, user: register!(unique_email("planted"), site.id)}
  end

  test "clears the password, authenticator and sessions, and leaves the account unconfirmed", %{
    user: user
  } do
    {:ok, %User{} = signed_in} = sign_in(user, @password)
    session = signed_in.__metadata__.token
    assert enable_totp!(user).totp_secret
    topic = LiveSockets.live_socket_id(user)
    MishkaCmsCore.TestEndpoint.subscribe(topic)

    assert {:ok, %User{}} = clear(user)

    cleared = fresh(user)
    assert is_nil(cleared.confirmed_at)
    assert is_nil(cleared.hashed_password)
    assert is_nil(cleared.totp_secret)
    assert is_nil(cleared.last_totp_at)
    assert Tokens.token_revoked?(Token, session)
    assert {:error, _refused} = sign_in(user, @password)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
  end

  test "signs the sessions out of an account that has no password", %{user: user} do
    assert {:ok, %User{}} = clear(user)
    {:ok, session, _claims} = AshAuthentication.Jwt.token_for_user(fresh(user))

    assert {:ok, %User{}} = clear(user)

    assert Tokens.token_revoked?(Token, session)
  end

  test "refuses a confirmed account and leaves its password", %{user: user} do
    confirmed =
      user
      |> Ash.Changeset.for_update(:confirm_by_admin, %{}, authorize?: false, tenant: user.site_id)
      |> Ash.update!()

    assert {:error, %Ash.Error.Invalid{}} = clear(confirmed)
    assert fresh(user).hashed_password
  end

  test "is refused to any actor, the account itself included", %{user: user} do
    assert {:error, %Ash.Error.Forbidden{}} =
             user
             |> Ash.Changeset.for_update(:clear_unconfirmed, %{},
               actor: user,
               tenant: user.site_id
             )
             |> Ash.update()

    assert fresh(user).hashed_password
  end

  defp clear(user) do
    user
    |> fresh()
    |> Ash.Changeset.for_update(:clear_unconfirmed, %{}, tenant: user.site_id, authorize?: false)
    |> Ash.update()
  end

  defp register!(email, site_id) do
    User
    |> Ash.Changeset.for_create(
      :register_with_password,
      %{email: email, password: @password, password_confirmation: @password},
      authorize?: false
    )
    |> Ash.Changeset.set_tenant(site_id)
    |> Ash.create!()
  end

  defp sign_in(user, password) do
    User
    |> Ash.Query.for_read(
      :sign_in_with_password,
      %{email: to_string(user.email), password: password},
      tenant: user.site_id
    )
    |> Ash.read_one()
  end

  defp enable_totp!(user) do
    started =
      user
      |> Ash.Changeset.for_update(:setup_with_totp, %{}, actor: user, tenant: user.site_id)
      |> Ash.update!()

    secret =
      started.__metadata__.totp_url
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()
      |> Map.fetch!("secret")
      |> Base.decode32!(padding: false)

    user
    |> Ash.Changeset.for_update(
      :confirm_setup_with_totp,
      %{
        setup_token: started.__metadata__.setup_token,
        code: NimbleTOTP.verification_code(secret)
      },
      actor: user,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  defp fresh(user), do: Ash.get!(User, user.id, tenant: user.site_id, authorize?: false)
end
