# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.VisitorKey do
  @moduledoc """
  What tells one visitor of a site from another before anybody signs in: a random key made once per
  browser session, so an extension can keep something for a guest, such as a cart or a wish list,
  and find it again on their next page.

  `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.confirm_tenant/2` keeps it, so a host whose browser
  pipeline already plugs that has nothing to add. The session holds 32 random bytes; what anything
  else is handed is derived from them and the site's id, so the same browser has another key on each
  site and no key leads back to the session.

  ## Where it is handed

    * `@visitor_key` on a page and its layout, for every LiveView of a live session with
      `{MishkaCmsCore.LiveUserAuth, :live_user_lazy}`.
    * `visitor_key` in the map of `MishkaCmsCore.Runtime.PageSource.given/2`.
    * A component that declares the attribute, from a template that hands it over. One that does not
      declare it never sees it:

          <.component component_name="wish-list" visitor_key={assigns[:visitor_key]} … />

    * A controller behind the browser pipeline, with `of/1`.

  It is `nil` where there is no visitor's session, such as the visual editor and a preview.

  ## It is a secret

  Whoever names a guest's key is that guest, so it is a struct no template can draw: it has no
  `Phoenix.HTML.Safe`, `String.Chars` or JSON encoding, and `inspect/1`, which logs and error
  reports use, shows none of it. Store `hash/1`, never the key, and take the key from the server's
  assigns, never from an event's params or an address.

  ## Signing in and out

  The key belongs to whom it was made for: a guest, or one account. When the session's user is
  somebody else, `settle/2` makes a new one, so:

    * a guest who signs in leaves the guest's key behind. First, `signed_in_event/0` hands it to
      every plugin once, so what was kept for the guest can move to the account;
    * after a sign-out, an expired session or a revoked token, the next person at that browser
      starts with a key nobody used, whatever was kept under the last.

  A page left open keeps the key it was opened with until it is loaded again, so a tab opened before
  the sign-in can still write under the guest's key after it was claimed.

  ## Taking over what a guest had

      defmodule MyExtension.Plugins.ClaimWishList do
        use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

        @impl true
        def call(%{site_id: site_id, user: user, visitor_key: key} = given) do
          MyExtension.claim_wish_list(site_id, VisitorKey.hash(key), user)
          {:reply, given}
        end
      end

  It runs on the first request after the sign-in, before the page is drawn. Two requests sent at the
  same moment may both run it, so claiming twice has to be the same as once. A plugin that raises, or
  is not loaded yet, keeps the guest's key for the next request to try again.
  """

  import Plug.Conn, only: [get_session: 2, put_session: 3]

  alias MishkaInstaller.Event.Hook

  @derive {Inspect, only: []}
  @enforce_keys [:value]
  defstruct [:value, :owner]

  @opaque t :: %__MODULE__{value: binary(), owner: term()}

  @session_key "visitor_key"
  @signed_in "web:request:visitor_signed_in"
  @bytes 32

  @doc """
  The event a guest's key is handed to as they sign in, with
  `%{site_id: site_id, user: user, visitor_key: key}`, the key as the site's pages had it.
  """
  @spec signed_in_event() :: String.t()
  def signed_in_event, do: @signed_in

  @doc """
  Keeps the session's key: made when there is none, made anew when it was somebody else's. For
  `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.confirm_tenant/2`, which knows whose session it is.
  """
  @spec settle(Plug.Conn.t(), %{required(:id) => String.t(), optional(atom()) => term()}) ::
          Plug.Conn.t()
  def settle(%Plug.Conn{halted: true} = conn, _site), do: conn

  def settle(%Plug.Conn{} = conn, %{id: site_id}) do
    user = conn.assigns[:current_user]
    owner = owner(user)

    case get_session(conn, @session_key) do
      %__MODULE__{owner: ^owner} -> conn
      %__MODULE__{owner: nil} = guest -> signed_in(conn, for_site(guest, site_id), site_id, user)
      _nobodys_or_somebody_elses -> renew(conn, owner)
    end
  end

  @doc """
  The visitor's key on the site they are on, from a `conn` behind the browser pipeline or from the
  session a LiveView mounts with; `nil` when either has no key or no site.
  """
  @spec of(Plug.Conn.t() | map()) :: t() | nil
  def of(%Plug.Conn{assigns: %{current_site: %{id: site_id}}} = conn),
    do: conn |> get_session(@session_key) |> for_site(site_id)

  def of(%{@session_key => key, "current_site" => %{id: site_id}}), do: for_site(key, site_id)
  def of(_no_session), do: nil

  @doc """
  The key as a record may store it and find it by: a SHA-256, 64 lowercase hex characters, which
  does not give the key back.
  """
  @spec hash(t()) :: String.t()
  def hash(%__MODULE__{value: value}),
    do: :sha256 |> :crypto.hash(value) |> Base.encode16(case: :lower)

  defp signed_in(conn, key, site_id, user) do
    given = %{site_id: site_id, user: user, visitor_key: key}

    case Hook.call(@signed_in, given, cannot_run: :not_claimed, raised: :not_claimed) do
      :not_claimed -> conn
      _claimed -> renew(conn, owner(user))
    end
  end

  defp renew(conn, owner) do
    key = %__MODULE__{value: :crypto.strong_rand_bytes(@bytes), owner: owner}
    put_session(conn, @session_key, key)
  end

  defp for_site(%__MODULE__{value: value} = key, site_id),
    do: %{key | value: :crypto.mac(:hmac, :sha256, value, "visitor_key:" <> site_id)}

  defp for_site(_no_key, _site_id), do: nil

  defp owner(%{id: id}), do: id
  defp owner(_guest), do: nil
end
