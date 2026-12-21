# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SafeFetch do
  @moduledoc """
  Reaching an address someone else typed, an admin or an agent, without letting it reach the
  server's own network: the guard against server-side request forgery (SSRF) that every part of the
  CMS fetching a URL it was given goes through. `MishkaCmsCore.Runtime.Media`'s `upload_from_url`
  uses it, and an extension downloading an export file or connecting to a source an admin named
  calls the same two functions.

    * `check/2` says whether an address is safe to connect to, without connecting, and answers the
      address to connect to and the options that make a client connect there;
    * `request/2` runs a `Req` request to an address `check/2` allowed;
    * `download/2` checks the address, downloads it into a temporary file and answers its path.

  Both answer `{:error, sentence}` for a refusal, the sentence one a person or an agent can read.

  ## What is refused

    * an address that is not `https`, names no host, or carries a user name or password;
    * a host that is not a valid international domain name. A Unicode host
      (`https://bücher.de/x.png`) is read in its ACE form first (`MishkaCmsCore.Runtime.Idna.url/1`),
      which is the name resolved, sent for TLS and in `Host`; an address with no byte over 127 is
      read as written;
    * a host whose name resolves to no address, or to any address that is not public: loopback,
      private ranges, carrier-grade NAT, link-local (the cloud metadata address `169.254.169.254`
      among them), multicast, reserved, documentation and benchmark ranges, and for IPv6 the
      unspecified and loopback addresses, IPv4-mapped and translated ones, unique-local
      (`fc00::/7`, AWS's `fd00:ec2::254` among them), link-local, site-local, multicast,
      documentation, 6to4 and Teredo.

  ## Connecting where it was checked

  The name is resolved once and the connection is made to the address that was checked, never
  resolved again, so a name that answers a public address to the check and a private one to the
  connection (DNS rebinding) reaches nothing. The original host still names the server for TLS
  (SNI and certificate verification) and the `Host` header (Mint's `:hostname`).

  ## No pool left behind

  A `Req` request with `connect_options` of its own starts a Finch pool for those options and
  keeps it for good, so a caller naming many hosts, or the same host with another timeout, would
  grow pools without end. Every request here goes through one Finch instance the core supervises
  (`child_spec/1`), on a pool of its own, started for that request with the host for TLS and
  stopped when the request ends, so no connection or pool outlives it. A pool whose caller died
  before stopping it stops after a minute without use.

  ## Downloading

  No redirect is followed blindly: each `Location` is checked as the first address was, up to
  `:max_redirects`. The body is written to a temporary file owned by the calling process
  (`Plug.Upload.random_file!/1`, removed when it ends) as it streams, and the download stops at
  `:max_bytes`, at the `:timeout` deadline, on an answer other than `200` and on a `Content-Type`
  outside `:content_types`. Nothing is retried and nothing is decompressed.

  ## Options

    * `:max_bytes` — the most a download may be, `10_000_000` by default;
    * `:timeout` — milliseconds the whole download may take, connecting included, `15_000` by
      default;
    * `:content_types` — the media types accepted, such as `["image/png", "image/*"]`; `nil`, the
      default, accepts any;
    * `:max_redirects` — `3` by default, `0` to follow none;
    * `:resolver` — a function from a host name to `{:ok, [address]}` or `{:error, reason}`,
      `:inet.getaddrs/2` for IPv4 and IPv6 by default;
    * `:req_options` — merged into the `Req` request last, such as a test's `plug:`; its
      `connect_options` are added to the checked host's, which they never replace.

  `config :mishka_cms_core, MishkaCmsCore.Runtime.SafeFetch, [...]` sets defaults for all of these,
  which a call's own options override.

  ## Telemetry

    * `[:mishka_cms, :safe_fetch, :download]` — a span around a download. Metadata: `host`; the stop
      event adds `result` (`:ok` or `:error`).
    * `[:mishka_cms, :safe_fetch, :refused]` — an address or an answer was refused. Metadata: `host`
      and `reason`, one of `:scheme`, `:credentials`, `:host`, `:unresolved`, `:address`, `:redirect`,
      `:status`, `:content_type`, `:too_large`, `:timeout`, `:unreachable`.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Idna

  import Bitwise

  @defaults [max_bytes: 10_000_000, timeout: 15_000, content_types: nil, max_redirects: 3]

  @blocked_v4 [
    {{0, 0, 0, 0}, 8},
    {{10, 0, 0, 0}, 8},
    {{100, 64, 0, 0}, 10},
    {{127, 0, 0, 0}, 8},
    {{169, 254, 0, 0}, 16},
    {{172, 16, 0, 0}, 12},
    {{192, 0, 0, 0}, 24},
    {{192, 0, 2, 0}, 24},
    {{192, 88, 99, 0}, 24},
    {{192, 168, 0, 0}, 16},
    {{198, 18, 0, 0}, 15},
    {{198, 51, 100, 0}, 24},
    {{203, 0, 113, 0}, 24},
    {{224, 0, 0, 0}, 4},
    {{240, 0, 0, 0}, 4}
  ]

  @blocked_v6 [
    {{0, 0, 0, 0, 0, 0, 0, 0}, 96},
    {{0, 0, 0, 0, 0, 0xFFFF, 0, 0}, 96},
    {{0x64, 0xFF9B, 0, 0, 0, 0, 0, 0}, 96},
    {{0x64, 0xFF9B, 1, 0, 0, 0, 0, 0}, 48},
    {{0x100, 0, 0, 0, 0, 0, 0, 0}, 64},
    {{0x2001, 0, 0, 0, 0, 0, 0, 0}, 23},
    {{0x2001, 0xDB8, 0, 0, 0, 0, 0, 0}, 32},
    {{0x2002, 0, 0, 0, 0, 0, 0, 0}, 16},
    {{0xFC00, 0, 0, 0, 0, 0, 0, 0}, 7},
    {{0xFE80, 0, 0, 0, 0, 0, 0, 0}, 10},
    {{0xFEC0, 0, 0, 0, 0, 0, 0, 0}, 10},
    {{0xFF00, 0, 0, 0, 0, 0, 0, 0}, 8}
  ]

  @redirects [301, 302, 303, 307, 308]

  @finch MishkaCmsCore.Runtime.SafeFetch.Finch
  @pool [size: 1, count: 1, pool_max_idle_time: 60_000]

  @typedoc "Where `check/2` says to connect."
  @type target :: %{
          url: String.t(),
          host: String.t(),
          address: :inet.ip_address(),
          connect_options: keyword()
        }

  @doc """
  Whether `url` is safe to connect to, connecting to nothing. Answers the target to connect to:
  `url` with the checked address in place of the host, the original `host`, the `address`, and the
  `connect_options` that connect there and still name the host for TLS.

      {:ok, target} = SafeFetch.check("https://example.com/export.xml")
      SafeFetch.request(target, redirect: false)

  A redirect such a request answers is an address of its own: check it again before following it.
  """
  @spec check(String.t(), keyword()) :: {:ok, target()} | {:error, String.t()}
  def check(url, opts \\ []) do
    options = options(opts)

    with {:ok, uri} <- parsed(url),
         {:ok, address} <- resolved(uri.host, options) do
      {:ok, target(uri, address)}
    end
  end

  @doc """
  Runs a `Req` request to `target`, as `check/2` answered it, with `options` merged into the
  request (`Req.new/1`'s options; `finch:` is this module's own, and a `url:` would replace the
  checked address, which only a test pointing at a local server does). The connection goes to the
  checked address and names the checked host for TLS; `options[:connect_options]` add to that (a
  connect `timeout`, a `transport_opts` such as `cacerts`) and never replace the host or the
  address family. The request runs on a Finch pool of its own, which is stopped when it ends, so
  nothing of it stays open. Answers what `Req.request/1` answers.

      {:ok, target} = SafeFetch.check("https://example.com/export.xml")
      {:ok, response} = SafeFetch.request(target, redirect: false, receive_timeout: 5_000)
  """
  @spec request(target(), keyword()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def request(target, options \\ []) do
    {connect, options} = Keyword.pop(options, :connect_options, [])
    tag = make_ref()

    request =
      [url: target.url]
      |> Req.new()
      |> Req.merge(options)
      |> Req.merge(finch: [name: @finch, pool_tag: tag])

    pool = request.url |> URI.to_string() |> Finch.Pool.new(tag: tag)
    :ok = Finch.start_pool(@finch, pool, pool_options(target, connect))
    result = Req.request(request)
    Finch.stop_pool(@finch, pool)
    result
  end

  @doc """
  The Finch instance `request/2` connects through, which the core's application supervises. It
  holds no pool of its own: each request starts one and stops it.
  """
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg), do: Finch.child_spec(name: @finch, pools: %{default: @pool})

  defp pool_options(target, connect) do
    transport =
      connect
      |> Keyword.get(:transport_opts, [])
      |> Keyword.merge(Keyword.get(target.connect_options, :transport_opts, []))

    connect_options =
      connect
      |> Keyword.merge(target.connect_options)
      |> Keyword.put(:transport_opts, transport)

    [connect_options: connect_options]
    |> Req.Finch.pool_options()
    |> Keyword.merge(@pool)
  end

  @doc """
  Downloads `url` into a temporary file after `check/2` allows it, following each redirect only
  once it is checked too, and answers the file's path. The file belongs to the calling process and
  is removed when that process ends.
  """
  @spec download(String.t(), keyword()) :: {:ok, Path.t()} | {:error, String.t()}
  def download(url, opts \\ []) do
    options = options(opts)
    deadline = System.monotonic_time(:millisecond) + options[:timeout]
    metadata = %{host: host(url)}

    :telemetry.span([:mishka_cms, :safe_fetch, :download], metadata, fn ->
      result = fetch(url, options, deadline, options[:max_redirects])
      {result, Map.put(metadata, :result, elem(result, 0))}
    end)
  end

  defp options(opts),
    do:
      @defaults
      |> Keyword.merge(Application.get_env(:mishka_cms_core, __MODULE__, []))
      |> Keyword.merge(opts)

  defp fetch(url, options, deadline, hops) do
    with {:ok, target} <- check(url, options),
         {:ok, response, path} <- requested(target, options, deadline) do
      answered(response, path, url, target, options, deadline, hops)
    end
  end

  defp answered(%{status: status} = response, path, url, target, options, deadline, hops)
       when status in @redirects do
    File.rm(path)

    case {Req.Response.get_header(response, "location"), hops} do
      {[location | _], hops} when hops > 0 ->
        url |> URI.merge(location) |> URI.to_string() |> fetch(options, deadline, hops - 1)

      _no_hop ->
        refused(
          target.host,
          :redirect,
          dgettext("errors", "The address sends the request on too many times.")
        )
    end
  end

  defp answered(%{status: 200} = response, path, _url, target, options, _deadline, _hops) do
    with nil <- Req.Response.get_private(response, :refused),
         :ok <- checked_type(response, options[:content_types]) do
      {:ok, path}
    else
      {reason, sentence} -> dropped(path, target.host, reason, sentence)
      :refused -> dropped(path, target.host, :content_type, type_sentence())
    end
  end

  defp answered(%{status: status}, path, _url, target, _options, _deadline, _hops),
    do:
      dropped(
        path,
        target.host,
        :status,
        dgettext("errors", "The address answered {$status} instead of the file.", status: status)
      )

  defp requested(target, options, deadline) do
    path = Plug.Upload.random_file!("mishka_fetch")
    {:ok, device} = File.open(path, [:write, :binary])
    remaining = max(deadline - System.monotonic_time(:millisecond), 1)

    result =
      [
        method: :get,
        redirect: false,
        retry: false,
        compressed: false,
        decode_body: false,
        receive_timeout: remaining,
        into: collector(device, options, deadline)
      ]
      |> Keyword.merge(Keyword.get(options, :req_options, []))
      |> Keyword.update(
        :connect_options,
        [timeout: remaining],
        &Keyword.put_new(&1, :timeout, remaining)
      )
      |> then(&request(target, &1))

    File.close(device)
    responded(result, path, target)
  end

  defp responded({:ok, response}, path, _target), do: {:ok, response, path}

  defp responded({:error, %{reason: :timeout}}, path, target),
    do:
      dropped(
        path,
        target.host,
        :timeout,
        dgettext("errors", "The address took too long to answer.")
      )

  defp responded({:error, _error}, path, target),
    do:
      dropped(
        path,
        target.host,
        :unreachable,
        dgettext("errors", "The address could not be reached.")
      )

  defp collector(device, options, deadline) do
    fn {:data, data}, {request, response} ->
      size = Req.Response.get_private(response, :size, 0) + byte_size(data)

      case collected(response, size, options, deadline) do
        :ok ->
          IO.binwrite(device, data)
          {:cont, {request, Req.Response.put_private(response, :size, size)}}

        :skip ->
          {:halt, {request, response}}

        {:refused, reason, sentence} ->
          {:halt, {request, Req.Response.put_private(response, :refused, {reason, sentence})}}
      end
    end
  end

  defp collected(%{status: status}, _size, _options, _deadline) when status != 200, do: :skip

  defp collected(response, size, options, deadline) do
    cond do
      checked_type(response, options[:content_types]) != :ok ->
        {:refused, :content_type, type_sentence()}

      size > options[:max_bytes] or declared_size(response) > options[:max_bytes] ->
        {:refused, :too_large,
         dgettext("errors", "The file is larger than {$most} bytes.", most: options[:max_bytes])}

      System.monotonic_time(:millisecond) > deadline ->
        {:refused, :timeout, dgettext("errors", "The address took too long to answer.")}

      true ->
        :ok
    end
  end

  defp checked_type(_response, nil), do: :ok

  defp checked_type(response, accepted) do
    type =
      response
      |> Req.Response.get_header("content-type")
      |> List.first("")
      |> String.split(";")
      |> hd()
      |> String.trim()
      |> String.downcase()

    case Enum.any?(accepted, &type_matches?(type, &1)) do
      true -> :ok
      false -> :refused
    end
  end

  defp type_matches?(type, accepted) do
    case String.split(String.downcase(accepted), "/") do
      [major, "*"] -> String.starts_with?(type, major <> "/")
      _exact -> type == String.downcase(accepted)
    end
  end

  defp type_sentence,
    do: dgettext("errors", "The address answered a kind of file that is not accepted here.")

  defp declared_size(response) do
    with [length | _] <- Req.Response.get_header(response, "content-length"),
         {size, ""} <- Integer.parse(length) do
      size
    else
      _unknown -> 0
    end
  end

  defp parsed(url) when is_binary(url) do
    case Idna.url(url) do
      {:ok, ascii} ->
        ascii_parsed(ascii)

      {:error, _not_a_name} ->
        refused(
          nil,
          :host,
          dgettext("errors", "The address's host is not a valid domain name.")
        )
    end
  end

  defp parsed(_url),
    do: refused(nil, :scheme, dgettext("errors", "Only an https:// address is accepted."))

  defp ascii_parsed(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", userinfo: nil, host: host} = uri}
      when is_binary(host) and host != "" ->
        {:ok, uri}

      {:ok, %URI{scheme: "https", userinfo: userinfo} = uri} when is_binary(userinfo) ->
        refused(
          uri.host,
          :credentials,
          dgettext("errors", "An address with a user name or password is not accepted.")
        )

      {:ok, %URI{scheme: "https"} = uri} ->
        refused(uri.host, :host, dgettext("errors", "The address names no host."))

      _other ->
        refused(nil, :scheme, dgettext("errors", "Only an https:// address is accepted."))
    end
  end

  # `:inet.parse_address/1` reads the legacy IPv4 forms a resolver may also take (`127.1`,
  # `2130706433`, `0x7f000001`), so a literal address is checked here on every OS.
  defp resolved(host, options) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, address} -> public([address], host)
      {:error, _not_literal} -> host |> lookup(options[:resolver]) |> public(host)
    end
  end

  defp lookup(host, nil) do
    name = String.to_charlist(host)

    case {:inet.getaddrs(name, :inet), :inet.getaddrs(name, :inet6)} do
      {{:error, _v4}, {:error, _v6}} -> []
      {v4, v6} -> found(v4) ++ found(v6)
    end
  end

  defp lookup(host, resolver) when is_function(resolver, 1) do
    case resolver.(host) do
      {:ok, addresses} when is_list(addresses) -> addresses
      _none -> []
    end
  end

  defp found({:ok, addresses}), do: addresses
  defp found({:error, _reason}), do: []

  defp public([], host),
    do: refused(host, :unresolved, dgettext("errors", "The address's host could not be found."))

  defp public([first | _rest] = addresses, host) do
    case Enum.all?(addresses, &public?/1) do
      true ->
        {:ok, first}

      false ->
        refused(
          host,
          :address,
          dgettext("errors", "The address points inside a private network.")
        )
    end
  end

  @doc """
  Whether `address` is a public one a request may reach: `false` for every range `check/2`
  refuses, IPv4 and IPv6, and for anything that is not an address.
  """
  @spec public?(term()) :: boolean()
  def public?({_a, _b, _c, _d} = address), do: not Enum.any?(@blocked_v4, &within?(address, &1))

  def public?({_a, _b, _c, _d, _e, _f, _g, _h} = address),
    do: not Enum.any?(@blocked_v6, &within?(address, &1))

  def public?(_address), do: false

  defp within?(address, {block, bits}) do
    shift = width(address) - bits
    number(address) >>> shift == number(block) >>> shift
  end

  defp width(address) when tuple_size(address) == 4, do: 32
  defp width(_address), do: 128

  defp number(address) when tuple_size(address) == 4,
    do: address |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< 8 ||| &1))

  defp number(address),
    do: address |> Tuple.to_list() |> Enum.reduce(0, &(&2 <<< 16 ||| &1))

  defp target(uri, address) do
    literal = address |> :inet.ntoa() |> to_string()

    %{
      url: URI.to_string(%{uri | host: literal}),
      host: uri.host,
      address: address,
      connect_options: [hostname: uri.host] ++ family(address)
    }
  end

  defp family(address) when tuple_size(address) == 8, do: [transport_opts: [inet6: true]]
  defp family(_address), do: []

  defp host(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{host: host}} -> host
      _not_an_address -> nil
    end
  end

  defp host(_url), do: nil

  defp dropped(path, host, reason, sentence) do
    File.rm(path)
    refused(host, reason, sentence)
  end

  defp refused(host, reason, sentence) do
    :telemetry.execute([:mishka_cms, :safe_fetch, :refused], %{}, %{host: host, reason: reason})
    {:error, sentence}
  end
end
