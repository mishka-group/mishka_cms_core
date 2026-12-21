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

    * a guest who signs in has a key of the account's own from the first request on. The guest's key
      is handed to every plugin of `signed_in_event/0`, so what was kept for the guest can move to
      the account;
    * after a sign-out, an expired session or a revoked token, the next person at that browser
      starts with a key nobody used, whatever was kept under the last. That holds for a session that
      ended before any page was opened with it, too.

  A page left open keeps the key it was opened with until it is loaded again, so a tab opened before
  the sign-in can still write under the guest's key after it was claimed.

  ## Taking over what a guest had

      defmodule MyExtension.Plugins.ClaimWishList do
        use MishkaInstaller.Event.Hook, event: "web:request:visitor_signed_in"

        @impl true
        def call(%{site_id: site_id, user_id: user_id, visitor_key: key} = given) do
          MyExtension.claim_wish_list(site_id, VisitorKey.hash(key), user_id)
          {:reply, given}
        end
      end

  It runs on the first request after the sign-in, before the page is drawn. `{:reply, given}` says
  the claim is done, with nothing found as with something moved, and the key is forgotten. A plugin
  that could not do it raises: the claim is then tried again on the account's next requests, and on
  nobody else's, until it is done or the session ends. The same goes for a plugin that is not loaded
  yet. Until then the account's pages do not show what the guest had.

  The key may come more than once for the same account: two requests sent at the same moment both
  bring it, and a plugin that did its part is asked again when a later one raises. So a claim moves
  what it finds under the hash in one step that takes it away from there, and finding nothing is a
  claim done.

  The account comes as its id: what a plugin was handed is written to the log when it raises, and a
  user's record would put their email there.
  """

  import Plug.Conn, only: [get_session: 2, put_private: 3, put_session: 3]

  require Logger

  alias MishkaCmsCore.Agent.Redactor
  alias MishkaInstaller.Event.Hook

  # `value` is the browser's secret and `owner` whose it is: an account's id, or `nil` for a guest.
  # `unclaimed` is the secret the owner had as a guest, held until the plugins have claimed it. It
  # lives inside the account's own key, so it goes wherever that goes: to nobody else.
  @derive {Inspect, only: []}
  @enforce_keys [:value]
  defstruct [:value, :owner, :unclaimed]

  @opaque t :: %__MODULE__{value: binary(), owner: term(), unclaimed: binary() | nil}

  @session_key "visitor_key"
  @session_token "user_token"
  @arrived_signed_in :mishka_cms_arrived_signed_in
  @signed_in "web:request:visitor_signed_in"
  @bytes 32

  @doc """
  The event a guest's key is handed to as they sign in, with
  `%{site_id: site_id, user_id: user_id, visitor_key: key}`, the key as the site's pages had it.
  """
  @spec signed_in_event() :: String.t()
  def signed_in_event, do: @signed_in

  @doc """
  Notes that the request came with an account's token, before anything reads or drops it. For
  `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.call/2`: `settle/2` runs once a dead token is already
  gone, and has to tell a guest from somebody whose session just ended.
  """
  @spec arrive(Plug.Conn.t()) :: Plug.Conn.t()
  def arrive(%Plug.Conn{} = conn),
    do: put_private(conn, @arrived_signed_in, token?(conn))

  @doc """
  Keeps the session's key: made when there is none, made anew when it was somebody else's. For
  `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.confirm_tenant/2`, which knows whose session it is.

  A session whose token could not be checked, as with the database away, has not ended and is left
  as it is.
  """
  @spec settle(Plug.Conn.t(), %{required(:id) => String.t(), optional(atom()) => term()}) ::
          Plug.Conn.t()
  def settle(%Plug.Conn{halted: true} = conn, _site), do: conn

  def settle(%Plug.Conn{} = conn, %{id: site_id}) do
    key = get_session(conn, @session_key)

    case conn.assigns[:current_user] do
      %{id: _id} = user -> settle_account(conn, key, user, site_id)
      _nobody -> settle_guest(conn, key)
    end
  end

  # A GUEST'S KEY IS NOT ALWAYS THIS GUEST'S. Between a sign-in and the first request after it the
  # session holds the token beside a key still owned by nobody. When that token is dead by then, the
  # key was the account's visitor's and whoever is here now is somebody else.
  defp settle_guest(conn, key) do
    cond do
      token?(conn) -> conn
      conn.private[@arrived_signed_in] -> put_key(conn, new(nil))
      match?(%__MODULE__{owner: nil}, key) -> conn
      true -> put_key(conn, new(nil))
    end
  end

  defp settle_account(conn, %__MODULE__{owner: id, unclaimed: nil}, %{id: id}, _site_id), do: conn

  defp settle_account(conn, %__MODULE__{owner: id} = key, %{id: id}, site_id),
    do: claim(conn, key, site_id)

  defp settle_account(conn, %__MODULE__{owner: nil, value: guests}, %{id: id}, site_id) do
    key = %{new(id) | unclaimed: guests}

    conn
    |> put_key(key)
    |> claim(key, site_id)
  end

  defp settle_account(conn, _nobodys_or_somebody_elses, %{id: id}, _site_id),
    do: put_key(conn, new(id))

  @doc """
  The visitor's key on the site they are on, from a `conn` behind the browser pipeline or from the
  session a LiveView mounts with; `nil` when either has no key or no site.
  """
  @spec of(Plug.Conn.t() | map()) :: t() | nil
  def of(%Plug.Conn{assigns: %{current_site: %{id: site_id}}} = conn),
    do: of(%{@session_key => get_session(conn, @session_key), "current_site" => %{id: site_id}})

  def of(%{@session_key => %__MODULE__{} = key, "current_site" => %{id: site_id}}),
    do: for_site(key, site_id)

  def of(_no_session), do: nil

  @doc """
  The key as a record may store it and find it by: a SHA-256, 64 lowercase hex characters, which
  does not give the key back.
  """
  @spec hash(t()) :: String.t()
  def hash(%__MODULE__{value: value}),
    do: :sha256 |> :crypto.hash(value) |> Base.encode16(case: :lower)

  defp claim(conn, %__MODULE__{unclaimed: guests, owner: user_id} = key, site_id) do
    given = %{site_id: site_id, user_id: user_id, visitor_key: for_site(guests, site_id)}

    case claimed(given) do
      :not_claimed -> conn
      _claimed -> put_key(conn, %{key | unclaimed: nil})
    end
  end

  # `Hook.call/3` answers for a plugin that raises and lets an `exit` or a `throw` through, such as a
  # `GenServer.call/2` that timed out. That would fail every page of the account, its sign-out too.
  # The reason holds the call's arguments and a frame may, so the log has the kind, a tag and arities.
  defp claimed(given) do
    Hook.call(@signed_in, given, cannot_run: :not_claimed, raised: :not_claimed)
  catch
    kind, reason ->
      %{module: module} = Redactor.error(kind, reason)

      Logger.error(
        "[VisitorKey] a plugin of #{@signed_in} did not finish: #{kind} " <>
          "#{inspect(module || tag(reason))}\n#{frames(__STACKTRACE__)}"
      )

      :not_claimed
  end

  defp tag(reason) when is_atom(reason), do: reason
  defp tag({reason, _detail}) when is_atom(reason), do: reason
  defp tag(_reason), do: :unnamed

  defp frames(stacktrace) do
    stacktrace
    |> Enum.map(fn
      {module, function, args, at} when is_list(args) -> {module, function, length(args), at}
      frame -> frame
    end)
    |> Exception.format_stacktrace()
  end

  defp new(owner), do: %__MODULE__{value: :crypto.strong_rand_bytes(@bytes), owner: owner}

  defp put_key(conn, key), do: put_session(conn, @session_key, key)

  defp token?(conn), do: is_binary(get_session(conn, @session_token))

  defp for_site(%__MODULE__{value: value}, site_id), do: for_site(value, site_id)

  defp for_site(value, site_id) when is_binary(value),
    do: %__MODULE__{value: :crypto.mac(:hmac, :sha256, value, "visitor_key:" <> site_id)}
end
