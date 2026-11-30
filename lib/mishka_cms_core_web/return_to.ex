# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.ReturnTo do
  @moduledoc """
  Where a sign-in goes back to, as a token this application signed.

  A page that sends a visitor to `/auth` with the address to come back to puts that address in the
  URL, and it then travels through the sign-in and register form actions and through the
  `sign_in_with_token` handoff before `MishkaCmsCoreWeb.AuthController` redirects to it. Everything
  on that road is writable by whoever is walking it, so a `return_to` taken at its word would make
  `/auth` the front door of a phishing site.

  Nothing here parses what arrives. `sign/2` takes a path the router itself matched — built with
  `~p`, never assembled from a parameter — and returns a `Phoenix.Token`; `verify/2` hands that
  exact path back, and hands back nothing for a token that was tampered with, signed with another
  secret or salt, signed too long ago, or never a token at all. A plain path is never a token, so
  `?return_to=/en/members` and `?return_to=https://evil.example` are refused alike, and the caller
  sends whoever cannot be verified home.

  ## Links in an email

  A token minted for a page lasts fifteen minutes, long enough for a mistyped password and a second
  try. A link mailed to someone (the set-a-password link a store sends a buyer) is opened hours or
  days later, so `sign/3` with `max_age:` mints one that lasts that long, under a salt of its own:
  a page's short token can never be stretched into a long one, and `verify/2` accepts both.
  `MishkaCmsCore.Accounts.Helper.auth_link/5` signs its `return_to:` this way.

  ## A link that sets a first password

  A store that makes an account for a buyer gives it a random password, then mails the link that
  lets the buyer choose one. To the reset that link ends in, that account already had a password,
  so it would say the password was reset. `sign/3` with `setup: true` (and a `max_age:`) signs the
  path under a third salt, so the token says the link sets a password: `verify/2` hands its path
  back like any other, and `setup?/2` is `true` for it alone.
  `MishkaCmsCore.Accounts.Helper.auth_link/5` does this for its `setup: true`.
  """

  @salt "return_to"

  # Long enough for a mistyped password and a second try, short enough that an address bar someone
  # copied out of is no use to whoever they paste it to.
  @max_age 900

  # A token carried by a link in an email: its own lifetime is written into it by `sign/3`.
  @link_salt "return_to:link"

  # A link in an email that sets the account's first password, signed by `sign/3` with `setup: true`.
  @setup_salt "return_to:setup"

  # WHAT `Phoenix.Controller.redirect/2` REFUSES TO HAND OUT: with these turned away at signing
  # time, no token can ever verify into a value that redirect raises on. The first five are what a
  # browser's URL parser strips or reinterprets, which `Phoenix.URL` turns away; the null byte is
  # what `Plug.Conn.put_resp_header/3` turns away, since the address becomes a `location` header.
  # Both are lists this application does not own, so `MishkaCmsCoreWeb.Test.AuthControllerTest`
  # holds this one against the real `redirect/2` character by character rather than on trust — a
  # Phoenix or a Plug that refuses one more fails that test, instead of answering a visitor who just
  # signed in with a 500.
  @reinterpreted ["\\", "/%09", "/\t", "\n", "\r", "\0"]

  @typedoc "Whatever names the endpoint holding the secret: a conn, a socket, or the endpoint itself"
  @type context :: Plug.Conn.t() | Phoenix.LiveView.Socket.t() | module()

  @doc """
  Signs a same-site path into the opaque token that travels as `return_to`.

  Same-site is exactly what `Phoenix.Controller.redirect/2` will hand out: a single leading `/`, and
  none of the characters a browser's URL parser strips or reinterprets or a response header cannot
  carry. That is a rule about what a browser does with an address, not about how the address reads,
  so an escaped `/%2F/elsewhere.example` is a page of this site and is signed as one — nothing on
  the way to the browser turns that escape into another origin.

  Returns `nil` for anything else, so the sign-in it starts simply has nowhere to come back to.

  ## Options

    * `:max_age` — seconds the token stays good, for a link sent by email rather than followed
      from a page: `sign(endpoint, "/library", max_age: 7 * 86_400)`. Without it the token lasts
      fifteen minutes.
    * `:setup` — `true` for a mailed link that sets the account's first password, so `setup?/2`
      answers `true` for the token. Needs `:max_age`; without it nothing is signed.
  """
  @spec sign(context(), term(), keyword()) :: String.t() | nil
  def sign(context, path, opts \\ [])

  def sign(context, path, opts) when is_binary(path) do
    if same_site?(path),
      do: signed(context, path, Keyword.get(opts, :max_age), Keyword.get(opts, :setup, false))
  end

  def sign(_context, _path, _opts), do: nil

  defp signed(context, path, nil, false), do: Phoenix.Token.sign(context, @salt, path)

  defp signed(context, path, max_age, setup?) when is_integer(max_age) and max_age > 0,
    do: Phoenix.Token.sign(context, link_salt(setup?), path, max_age: max_age)

  defp signed(_context, _path, _max_age, _setup?), do: nil

  defp link_salt(true), do: @setup_salt
  defp link_salt(_mailed), do: @link_salt

  @doc """
  The sign-in address `sign_in` with `return_to` signed for `path`, the page a link to sign in sits
  on, so the visitor lands back there once signed in:

      <.link navigate={MishkaCmsCoreWeb.ReturnTo.returning(site_path("/:lang/auth", @lang), @current_path)}>

  `sign_in` alone when `path` is not a path of this site, is the home page `/` (where a sign-in goes
  anyway), or is the sign-in page itself or a page under it (`/auth/sign-out`), which there is
  nothing to come back to. The token is signed with the
  endpoint `config :mishka_cms_core, :endpoint` names and lasts as long as any other.

  The sign-out route follows one the same way, so the site header's Sign out stays on its page:

      <.form action={MishkaCmsCoreWeb.ReturnTo.returning("/auth/sign-out", @current_path)} method="delete">
  """
  @spec returning(String.t() | nil, term()) :: String.t() | nil
  def returning(sign_in, path) when is_binary(sign_in) and is_binary(path) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)

    with false <- path in ["/", sign_in] or String.starts_with?(path, sign_in <> "/"),
         token when is_binary(token) <- sign(endpoint, path) do
      sign_in <> "?" <> URI.encode_query(%{"return_to" => token})
    else
      _nothing_to_come_back_to -> sign_in
    end
  end

  def returning(sign_in, _path), do: sign_in

  @doc """
  Gives back the path a token was signed for, or `nil` when it cannot be verified: a page's token
  within its fifteen minutes, or an emailed link's within the `max_age` it was signed with.
  """
  @spec verify(context(), term()) :: String.t() | nil
  def verify(context, token) when is_binary(token) do
    with {:error, _page_token} <- Phoenix.Token.verify(context, @salt, token, max_age: @max_age),
         {:error, _link_token} <- Phoenix.Token.verify(context, @link_salt, token),
         {:error, _setup_token} <- Phoenix.Token.verify(context, @setup_salt, token) do
      nil
    else
      {:ok, path} when is_binary(path) -> if same_site?(path), do: path
      _unverifiable -> nil
    end
  end

  def verify(_context, _token), do: nil

  @doc """
  Whether `token` was signed for a mailed link that sets the account's first password —
  `sign/3` with `setup: true` — and still verifies. `false` for every other token and for anything
  that is not one, so a `return_to` written by hand cannot claim it.
  """
  @spec setup?(context(), term()) :: boolean()
  def setup?(context, token) when is_binary(token) do
    case Phoenix.Token.verify(context, @setup_salt, token) do
      {:ok, path} when is_binary(path) -> same_site?(path)
      _not_a_setup_link -> false
    end
  end

  def setup?(_context, _token), do: false

  # DEFENCE IN DEPTH RATHER THAN THE CHECK ITSELF: a path reaches `sign/2` from `~p`, which escapes
  # or raises on all of this rather than build it, so this can only fail for a later caller that
  # hands over something it did not build — and the signature, not this, is what keeps a stranger's
  # string out. Asked again on the way back so that a token minted before this module refused such a
  # value cannot be spent now.
  defp same_site?("//" <> _elsewhere), do: false
  defp same_site?("/" <> _here = path), do: not String.contains?(path, @reinterpreted)
  defp same_site?(_not_a_path), do: false
end
