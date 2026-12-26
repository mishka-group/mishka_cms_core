# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.AuthRateLimit do
  @moduledoc """
  How often someone may sign in with a password, ask for a password reset, ask for a sign-in link
  and try their current password to change it: the backend and the keys
  `MishkaCmsCore.Accounts.User` gives `ash_rate_limiter` for those four actions, and what to tell
  whoever was refused.

  The first three are counted twice, per IP address and per account; a registration once, per IP
  address; a password change once, per signed-in account. Every attempt counts, right or wrong, but
  for the codes of a second factor: a right one, once it is spent, takes the account's count back to
  none (`forget_codes/2`), so only the wrong ones since the last right one are held against it. The
  DSL numbers are the defaults:

  | action | per IP address | per account | setting |
  |--------|----------------|-------------|---------|
  | `sign_in_with_password` | 30 per 5 minutes | 10 per 15 minutes | `security.sign_in_per_*` |
  | `request_password_reset_token` | 10 per hour | 3 per hour | `security.reset_request_per_*` |
  | `request_magic_link` | 10 per hour | 3 per hour | `security.magic_link_per_*` |
  | `register_with_password` | 10 per hour | — | `security.register_per_ip` |
  | `register_with_provider`, every sign-in provider's | 30 per 5 minutes | — | `security.sign_in_per_ip` |
  | `change_password` | — | 10 per 15 minutes | `security.change_password_per_account` |
  | `verify_with_totp`, `confirm_setup_with_totp`, `verify_with_recovery_code` | — | 5 per 5 minutes, together | `security.totp_per_account` |

  ## The cooldown

  Each address is also sent at most one sign-in link and one reset mail per cooldown: once
  `request_magic_link` or `request_password_reset_token` has been let through for an address, the
  next request for it is refused until the cooldown ends, so a double press, a resend button or a
  script cannot send a second mail on the heels of the first. The cooldown is
  `security.magic_link_cooldown` and `security.reset_request_cooldown`, in seconds (60 unless a master
  changes it, `0` for none), keyed `"auth:<action>:cooldown:<site id | master>:<digest of the email>"`
  by `by_cooldown/2`. It counts before the per-account limit, so a refused press spends none of the
  hour's allowance. `cooldown_left/3` is what a page reads to count the wait down, and
  `limited/1` names a refusal by it `key: :cooldown`.

  A master changes the numbers on the Settings page (`MishkaCmsCore.Settings`); the windows stay.
  `hit/3` reads the setting from the settings cache on every attempt, so a change takes effect on
  the next one. `config :mishka_cms_core, #{inspect(__MODULE__)}, limit: n` holds every action to
  `n` instead, for a test suite that signs in from one address.

  Every site is counted apart, masters together as one more. An account is its email, or its id
  once signed in; the address is the one `RemoteIp` reads with `remote_ip_options/0`, from the
  `ash_authentication_request` context: AshAuthentication writes it on the browser's `/api/auth`
  routes, `MishkaCmsCore.Runtime.Plugs.AuthRateLimitPlug` on the JSON:API and the sign-in pages'
  forms from `MishkaCmsWeb.RuntimeLive`'s `@client_request`. An IPv6 client is counted by its /64,
  and an IPv4 address written as IPv6 (`::ffff:192.0.2.7`) as that IPv4 address. An action run
  without it is counted under the address `"unknown"`.
  """
  @behaviour AshRateLimiter.Backend

  use Gettext, backend: MishkaCmsCore.Gettext

  alias AshRateLimiter.LimitExceeded
  alias MishkaCmsCore.Runtime.States.RateLimitState
  alias MishkaCmsCore.Settings

  @type limited :: %{
          action: :sign_in | :reset_request | :magic_link | :register | :change_password | :totp,
          key: :ip | :account | :cooldown,
          retry_after: pos_integer()
        }

  @buckets %{
    sign_in_with_password: "sign_in",
    request_password_reset_token: "reset_request",
    request_magic_link: "magic_link",
    register_with_password: "register",
    # A provider's sign-in is a sign-in, whether or not it makes the account.
    register_with_provider: "sign_in",
    change_password: "change_password",
    verify_with_totp: "totp",
    confirm_setup_with_totp: "totp",
    verify_with_recovery_code: "totp"
  }

  @actions %{
    "sign_in" => :sign_in,
    "reset_request" => :reset_request,
    "magic_link" => :magic_link,
    "register" => :register,
    "change_password" => :change_password,
    "totp" => :totp
  }

  @scopes %{"ip" => :ip, "account" => :account, "cooldown" => :cooldown}

  @cooldown_buckets %{magic_link: "magic_link", reset_request: "reset_request"}

  @titles %{
    sign_in: gettext_noop("Too many sign-in attempts"),
    reset_request: gettext_noop("Too many password reset requests"),
    magic_link: gettext_noop("Too many sign-in link requests"),
    register: gettext_noop("Too many new accounts"),
    change_password: gettext_noop("Too many password change attempts"),
    totp: gettext_noop("Too many authenticator codes")
  }

  @cooldown_titles %{
    magic_link: gettext_noop("A sign-in link was just sent"),
    reset_request: gettext_noop("Reset instructions were just sent")
  }

  # Cloudflare Workers' address for a request to another zone. It lies inside Cloudflare's
  # 2a06:98c0::/29, which production trusts as a proxy, so without this a Worker's own
  # `x-forwarded-for` would be believed and every one of its requests counted as a new visitor.
  @clients ["2a06:98c0:3600::103"]

  @doc """
  Counts one hit on `key` in `MishkaCmsCore.Runtime.States.RateLimitState`, held to the setting
  `"security.<action>_per_<ip|account>"` the key names, or `limit` while that holds no positive
  integer.

  A cooldown key is held to one hit in a window of `"security.<action>_cooldown"` seconds, or `per`
  while that holds no integer of `0` or more; `0` lets every hit through and counts none.
  """
  @impl AshRateLimiter.Backend
  def hit(key, per, limit) do
    case String.split(key, ":", parts: 4) do
      [_auth, action, "cooldown", _site_and_id] ->
        cooldown_hit(key, action, per, limit)

      [_auth, action, scope, _site_and_id] ->
        RateLimitState.hit(key, per, limit_for(action, scope, limit))
    end
  end

  defp limit_for(action, scope, written) do
    case configured() || Settings.get("security.#{action}_per_#{scope}", written) do
      limit when is_integer(limit) and limit > 0 -> limit
      _not_a_limit -> written
    end
  end

  defp cooldown_hit(key, action, per, limit) do
    case cooldown_window(action, per) do
      0 -> {:allow, 0}
      window -> RateLimitState.hit(key, window, configured() || limit)
    end
  end

  defp cooldown_window(action, written) do
    case Settings.get("security.#{action}_cooldown") do
      seconds when is_integer(seconds) and seconds >= 0 -> :timer.seconds(seconds)
      _not_a_cooldown -> written
    end
  end

  defp configured, do: Application.get_env(:mishka_cms_core, __MODULE__, [])[:limit]

  @doc """
  The key an attempt is counted under by the address it came from, within its site:
  `"auth:<action>:ip:<site id | master>:<address>"`. The address of an IPv6 client is its /64
  (`"2001:db8:1:2::/64"`), and an IPv4 address written as IPv6 is that IPv4 address.
  """
  @spec by_address(Ash.Query.t() | Ash.ActionInput.t() | Ash.Changeset.t(), map()) :: String.t()
  def by_address(subject, context), do: key(subject, "ip", client(context))

  @doc """
  The key an attempt is counted under by the account it names, within its site:
  `"auth:<action>:account:<site id | master>:<digest of the email>"`.
  """
  @spec by_account(Ash.Query.t() | Ash.ActionInput.t(), map()) :: String.t()
  def by_account(subject, _context), do: key(subject, "account", subject |> email() |> digest())

  @doc """
  The key a signed-in account's attempt on itself is counted under, within its site:
  `"auth:<action>:account:<site id | master>:<user id>"`. An action input names its account in the
  `:user` argument, as `verify_with_totp` does.
  """
  @spec by_user(Ash.Changeset.t() | Ash.ActionInput.t(), map()) :: String.t()
  def by_user(%Ash.Changeset{data: %{id: id}} = changeset, _context),
    do: key(changeset, "account", id)

  def by_user(%Ash.ActionInput{} = input, _context),
    do: key(input, "account", input |> Ash.ActionInput.get_argument(:user) |> Map.get(:id))

  @doc """
  Takes the count of second factor codes of the account `user_id` of the site `tenant` (`nil` for
  masters) back to none. Call it once a right code is spent and never before: whoever has no right
  code cannot reach it, so between two right codes of the account's owner a guesser has the tries of
  the limit and no more.
  """
  @spec forget_codes(String.t(), String.t() | nil) :: :ok
  def forget_codes(user_id, tenant) do
    RateLimitState.set("auth:totp:account:#{tenant || "master"}:#{user_id}", 1, 0)
    :ok
  end

  @doc """
  The key a request that mails the account it names waits out its cooldown under, within its site:
  `"auth:<action>:cooldown:<site id | master>:<digest of the email>"`.
  """
  @spec by_cooldown(Ash.Query.t() | Ash.ActionInput.t(), map()) :: String.t()
  def by_cooldown(subject, _context), do: key(subject, "cooldown", subject |> email() |> digest())

  @doc """
  The seconds left before another `:magic_link` or `:reset_request` may be mailed to `email` on the
  site `tenant` (`nil` for masters), `0` when it may be now. A read of the ETS table alone, the same
  answer whether or not an account holds the address.

      AuthRateLimit.cooldown_left(:magic_link, site.id, "someone@example.com")
      #=> 42
  """
  @spec cooldown_left(:magic_link | :reset_request, String.t() | nil, String.t() | nil) ::
          non_neg_integer()
  def cooldown_left(action, tenant, email) do
    key =
      "auth:#{Map.fetch!(@cooldown_buckets, action)}:cooldown:#{tenant || "master"}:#{digest(email)}"

    case RateLimitState.expires_at(key, 1) do
      0 -> 0
      expires_at -> max(div(expires_at - System.system_time(:millisecond) + 999, 1000), 0)
    end
  end

  defp key(%{action: %{name: name}, tenant: tenant}, scope, id),
    do: "auth:#{bucket(name)}:#{scope}:#{tenant || "master"}:#{id}"

  defp bucket(name), do: Map.fetch!(@buckets, name)

  defp email(%Ash.Query{} = query), do: Ash.Query.get_argument(query, :email)
  defp email(%Ash.ActionInput{} = input), do: Ash.ActionInput.get_argument(input, :email)

  defp digest(nil), do: "none"

  defp digest(email) do
    :sha256
    |> :crypto.hash(email |> to_string() |> String.trim() |> String.downcase())
    |> Base.url_encode64(padding: false)
  end

  defp client(%{ash_authentication_request: %{remote_ip: peer} = request}) do
    forwarded =
      for value <- Map.get(request, :x_forwarded_for) || [], do: {"x-forwarded-for", value}

    case RemoteIp.from(forwarded, remote_ip_options()) || parse(peer) do
      nil -> peer || "unknown"
      address -> network(address)
    end
  end

  defp client(_no_request), do: "unknown"

  defp parse(peer) when is_binary(peer) do
    case :inet.parse_strict_address(String.to_charlist(peer)) do
      {:ok, address} -> address
      {:error, _not_an_address} -> nil
    end
  end

  defp parse(_none), do: nil

  # One IPv6 client holds a whole /64, so a new address in it is not a new client.
  defp network({0, 0, 0, 0, 0, 0xFFFF, _, _} = mapped),
    do: mapped |> :inet.ipv4_mapped_ipv6_address() |> network()

  defp network({a, b, c, d, _, _, _, _}), do: "#{:inet.ntoa({a, b, c, d, 0, 0, 0, 0})}/64"
  defp network(ipv4), do: ipv4 |> :inet.ntoa() |> to_string()

  @doc """
  The options `RemoteIp` reads the client's address with: `x-forwarded-for`, right to left, passing
  over private addresses and `config :mishka_cms_core, :trusted_proxies` (IPs or CIDR ranges), but
  never over Cloudflare Workers' address for a request to another zone, `2a06:98c0:3600::103`. The
  endpoint's `plug RemoteIp` and the `/auth` socket take the same ones.
  """
  @spec remote_ip_options() :: keyword()
  def remote_ip_options,
    do: [
      headers: ["x-forwarded-for"],
      proxies: {__MODULE__, :trusted_proxies, []},
      clients: @clients
    ]

  @doc false
  @spec trusted_proxies() :: [String.t()]
  def trusted_proxies, do: Application.get_env(:mishka_cms_core, :trusted_proxies, [])

  @doc """
  Reads `config :mishka_cms_core, :trusted_proxies` the way every request does, and raises
  `ArgumentError` naming the first entry that is no IP or CIDR range. Call it before the endpoint
  starts, so a mistyped `TRUSTED_PROXY_RANGES` stops the boot.
  """
  @spec validate_trusted_proxies!() :: :ok
  def validate_trusted_proxies! do
    RemoteIp.from([], remote_ip_options())
    :ok
  end

  @doc """
  The refusal anywhere inside `reason`, or `nil`: an error or error class, a form's `raw_errors`,
  an `AshAuthentication.Errors.AuthenticationFailed`, or the JSON:API errors document written for
  one.

      AuthRateLimit.limited(Form.raw_errors(form, for_path: :all))
      #=> %{action: :sign_in, key: :account, retry_after: 812}
  """
  @spec limited(term()) :: limited() | nil
  def limited(%LimitExceeded{key: key, per: per}) when is_binary(key) do
    with ["auth", action, scope, _site_and_id] <- String.split(key, ":", parts: 4),
         %{} = limited <- named(action, scope) do
      Map.put(limited, :retry_after, retry_after(key, per))
    else
      _not_ours -> nil
    end
  end

  def limited(%{"code" => "rate_limited", "meta" => meta}) do
    with %{"action" => action, "limited_by" => scope, "retry_after" => seconds} <- meta,
         %{} = limited <- named(action, scope) do
      Map.put(limited, :retry_after, seconds)
    else
      _not_ours -> nil
    end
  end

  def limited(%{caused_by: cause}), do: limited(cause)
  def limited(%{errors: errors}) when is_list(errors), do: limited(errors)
  def limited(errors) when is_list(errors), do: Enum.find_value(errors, &limited/1)
  def limited(%{} = errors) when not is_struct(errors), do: errors |> Map.values() |> limited()
  def limited(_other), do: nil

  defp named(action, scope) do
    with {:ok, action} <- Map.fetch(@actions, action),
         {:ok, scope} <- Map.fetch(@scopes, scope),
         do: %{action: action, key: scope},
         else: (:error -> nil)
  end

  defp retry_after(key, per) do
    wait = RateLimitState.expires_at(key, per) - System.system_time(:millisecond)
    max(div(wait + 999, 1000), 1)
  end

  @seconds gettext_noop(
             ".input {$count :number}\n.match $count\none {{Try again in {$count} second.}}\n* {{Try again in {$count} seconds.}}"
           )
  @minutes gettext_noop(
             ".input {$count :number}\n.match $count\none {{Try again in {$count} minute.}}\n* {{Try again in {$count} minutes.}}"
           )

  @doc """
  What to tell whoever was refused: a title naming what they asked for too often, and how long to
  wait, in the reader's language.

      AuthRateLimit.describe(%{action: :sign_in, key: :account, retry_after: 90})
      #=> %{title: "Too many sign-in attempts", text: "Try again in 2 minutes."}

  `plain: true` writes the text with no bidi isolates around the count
  (`MishkaCmsCore.Localized.plain/3`), for an answer that is not a page, such as an API error.
  """
  @spec describe(limited(), keyword()) :: %{title: String.t(), text: String.t()}
  def describe(limited, opts \\ [])

  def describe(%{action: action, key: :cooldown, retry_after: seconds}, opts)
      when is_map_key(@cooldown_titles, action),
      do: %{
        title: Gettext.gettext(MishkaCmsCore.Gettext, Map.fetch!(@cooldown_titles, action)),
        text: wait(seconds, opts)
      }

  def describe(%{action: action, retry_after: seconds}, opts),
    do: %{
      title: Gettext.gettext(MishkaCmsCore.Gettext, Map.fetch!(@titles, action)),
      text: wait(seconds, opts)
    }

  defp wait(seconds, opts) when seconds < 60, do: words(@seconds, seconds, opts)
  defp wait(seconds, opts), do: words(@minutes, div(seconds + 59, 60), opts)

  defp words(msgid, count, opts) do
    if Keyword.get(opts, :plain, false),
      do: MishkaCmsCore.Localized.plain("default", msgid, count: count),
      else: Gettext.gettext(MishkaCmsCore.Gettext, msgid, count: count)
  end
end
