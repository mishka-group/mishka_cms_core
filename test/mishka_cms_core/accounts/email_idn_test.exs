# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.EmailIdnTest do
  @moduledoc """
  An account's email is stored with its domain in ACE form (`MishkaCmsCore.Accounts.Types.Email`),
  so `user@bücher.de` and `user@xn--bcher-kva.de` are one mailbox: registering the second spelling
  is refused as a taken address, and either spelling signs in. A domain that is not a valid
  international name, or a part before the `@` that is not ASCII, is refused.
  """
  use MishkaCmsCore.DataCase, async: true

  alias MishkaCmsCore.Accounts.Types.Email
  alias MishkaCmsCore.Accounts.User

  @moduletag :unit

  @password "Password123!"

  setup do
    %{site: create_site!(), n: System.unique_integer([:positive])}
  end

  defp context, do: %{private: %{ash_authentication?: true}}

  defp register(site_id, email) do
    User
    |> Ash.Changeset.for_create(
      :register_with_password,
      %{email: email, password: @password, password_confirmation: @password},
      tenant: site_id,
      context: context()
    )
    |> Ash.create()
  end

  defp sign_in(site_id, email) do
    User
    |> Ash.Query.for_read(:sign_in_with_password, %{email: email, password: @password},
      tenant: site_id,
      context: context()
    )
    |> Ash.read_one()
  end

  defp email_errors({:error, %Ash.Error.Invalid{errors: errors}}),
    do: for(%{field: :email} = error <- errors, do: error.message)

  test "a Unicode domain is stored in ACE form", %{site: site, n: n} do
    assert {:ok, user} = register(site.id, "user#{n}@Bücher.de")
    assert to_string(user.email) == "user#{n}@xn--bcher-kva.de"
  end

  test "the Unicode and the ACE spelling of an address are one account", %{site: site, n: n} do
    assert {:ok, user} = register(site.id, "user#{n}@bücher.de")

    assert [_taken | _] = site.id |> register("user#{n}@xn--bcher-kva.de") |> email_errors()

    assert {:ok, %User{id: id}} = sign_in(site.id, "user#{n}@xn--bcher-kva.de")
    assert id == user.id
    assert {:ok, %User{id: ^id}} = sign_in(site.id, "user#{n}@BÜCHER.de")
  end

  test "a domain that is not a valid name and a part before @ that is not ASCII are refused", %{
    site: site,
    n: n
  } do
    for email <- ["user#{n}@xn--zz.com", "user#{n}@ab--cd.com", "müller#{n}@bücher.de"] do
      assert [message] = site.id |> register(email) |> email_errors(), email
      assert MishkaGervaz.Errors.sentence?(message), message
    end
  end

  test "an address over 254 octets in ACE form is refused, though it is shorter in Unicode", %{
    site: site
  } do
    label = "äöüéèêëàáâãåæçìíîïñò"

    address =
      String.duplicate("a", 64) <> "@" <> Enum.map_join(1..7, ".", fn _ -> label end) <> ".de"

    assert String.length(address) < 254
    assert [_too_long] = site.id |> register(address) |> email_errors()
  end

  describe "the type" do
    test "casts a Unicode domain to ACE and leaves what it cannot convert for the validation" do
      assert {:ok, ci} = Ash.Type.cast_input(Email, "a@bücher.de", [])
      assert to_string(ci) == "a@xn--bcher-kva.de"

      assert {:ok, kept} = Ash.Type.cast_input(Email, "a@xn--zz.com", [])
      assert to_string(kept) == "a@xn--zz.com"

      assert {:ok, nil} = Ash.Type.cast_input(Email, nil, [])
      assert Ash.Type.storage_type(Email, []) == Ash.Type.storage_type(Ash.Type.CiString, [])
    end
  end
end
