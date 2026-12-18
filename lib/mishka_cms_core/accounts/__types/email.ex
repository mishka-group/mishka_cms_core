# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.Types.Email do
  @moduledoc """
  An email address, case-insensitive like `:ci_string` and stored as `citext`, whose domain is cast
  to its ACE form (`MishkaCmsCore.Runtime.Idna.email/1`): `user@bücher.de` is
  `user@xn--bcher-kva.de`, so the two spellings are one mailbox for `unique_email`, a sign-in and
  any filter on the address.

  It is the type of `User.email` and of every action argument that takes an address. The cast only
  converts: an address it cannot convert (`user@xn--zz.com`, `müller@bücher.de`) is kept as given,
  so a sign-in with it finds no account and `MishkaCmsCore.Accounts.Validations.ValidEmail` refuses
  it with a sentence where an account is written. An address with no byte over 127 is cast with no
  conversion.

      Ash.Type.cast_input(MishkaCmsCore.Accounts.Types.Email, "a@bücher.de", [])
      #=> {:ok, #Ash.CiString<"a@xn--bcher-kva.de">}
  """
  use Ash.Type.NewType, subtype_of: :ci_string

  alias MishkaCmsCore.Runtime.Idna

  @impl Ash.Type
  def cast_input(%Ash.CiString{} = value, constraints),
    do: value |> Ash.CiString.value() |> cast_input(constraints)

  def cast_input(value, constraints) when is_binary(value),
    do: value |> normalize() |> super(constraints)

  def cast_input(value, constraints), do: super(value, constraints)

  @doc """
  `email` with its domain in ACE form, or as given when it cannot be converted: the reading the
  type casts with, for code that compares an address it holds as text (a settings list, a
  provider's answer) with a stored one.

      normalize("User@Bücher.de")   #=> "User@xn--bcher-kva.de"
      normalize("user@xn--zz.com")  #=> "user@xn--zz.com"
  """
  @spec normalize(String.t()) :: String.t()
  def normalize(email) when is_binary(email) do
    case Idna.ascii?(email) do
      true -> email
      false -> email |> Idna.email() |> converted(email)
    end
  end

  defp converted({:ok, ace}, _email), do: ace
  defp converted({:error, _reason}, email), do: email
end
