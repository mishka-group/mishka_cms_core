# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Idna do
  @moduledoc """
  International domain names (IDNA, [UTS #46](https://www.unicode.org/reports/tr46/)) for every
  host and email address the core stores, through `Unicode.IDNA`.

  A name is stored and compared in its ASCII (ACE, `xn--`) form, the form a browser sends in a
  `Host` or `Origin` header and a mail server is given, and is shown to a person in Unicode only
  where that is safe (`display/1`). So an admin types `bücher.de`, the site is stored as
  `xn--bcher-kva.de`, a request for it is one lookup of the stored text with no conversion, and
  `user@bücher.de` and `user@xn--bcher-kva.de` are one mailbox.

  Every function runs `Unicode.IDNA` with its own defaults, the strict ones a browser uses:
  non-transitional processing (`straße.de` stays `xn--strae-oqa.de`, never `strasse.de`), the
  hyphen, bidi and joiner checks, the STD3 ASCII rules (letters, digits and `-` only, so
  `my_app.example.com` is refused) and the DNS lengths (63 octets a label, 253 a name, counted on
  the ACE form). No caller picks options.

  A conversion costs a few microseconds, so it runs when a value is written or shown in the admin,
  never on each request. Nothing here raises: a bad value, `nil` or a term that is not a string is
  `{:error, reason}`, and `message/1` turns a reason into a sentence for a form.

      Idna.host("Bücher.de")              #=> {:ok, "xn--bcher-kva.de"}
      Idna.host("xn--zz.com")             #=> {:error, :punycode_invalid}
      Idna.host("ab--cd.com")             #=> {:error, :hyphen_violation}
      Idna.site_address("https://bücher.de:8443")  #=> {:ok, "https://xn--bcher-kva.de:8443"}
      Idna.email("User@Bücher.de")        #=> {:ok, "User@xn--bcher-kva.de"}
      Idna.display("xn--bcher-kva.de")    #=> "bücher.de"
      Idna.display("аррӏе.com")           #=> "xn--80ak6aa92e.com"
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc """
  Why a value was refused: a reason of `Unicode.IDNA`, or one of the core's own. `:port` is a port
  where only a host may stand, `:scheme` an address where only a host may stand, `:local_part` an
  email whose part before the `@` is empty or not ASCII (it would need SMTPUTF8, which the mailer
  cannot send), `:local_part_too_long` more than 64 octets before the `@`, `:address_too_long`
  more than 254 octets in all and `:no_at` an email with no `@`.
  """
  @type reason ::
          Unicode.IDNA.error()
          | :port
          | :scheme
          | :local_part
          | :local_part_too_long
          | :address_too_long
          | :no_at

  @doc """
  A bare host, a Site's `host`, in its stored form: an ACE domain name or an IP address, with no
  port, no scheme, no IPv6 brackets and no root dot.

      host("Bücher.de")         #=> {:ok, "xn--bcher-kva.de"}
      host("example.com.")      #=> {:ok, "example.com"}
      host("[::1]")             #=> {:ok, "::1"}
      host("127.0.0.1")         #=> {:ok, "127.0.0.1"}
      host("bücher.de:8443")    #=> {:error, :port}
      host("https://a.com")     #=> {:error, :scheme}
      host("1.2.3.256")         #=> {:error, :invalid_ip_address}
  """
  @spec host(term()) :: {:ok, String.t()} | {:error, reason()}
  def host(value) when is_binary(value) do
    value
    |> String.trim()
    |> without_scheme()
    |> ascii_host()
  end

  def host(_value), do: {:error, :invalid_input}

  @doc """
  A Site's `frontend_domain` or one of its `allowed_origins` in its stored form: only the host is
  converted, and the scheme, the port and anything after them stay as written. A scheme-less
  `domain:port` stays scheme-less.

      site_address("bücher.de:3000")             #=> {:ok, "xn--bcher-kva.de:3000"}
      site_address("HTTPS://Bücher.de/path")     #=> {:ok, "HTTPS://xn--bcher-kva.de/path"}
      site_address("https://[::1]:4000")         #=> {:ok, "https://[::1]:4000"}
      site_address("https://xn--zz.com")         #=> {:error, :punycode_invalid}
  """
  @spec site_address(term()) :: {:ok, String.t()} | {:error, reason()}
  def site_address(value) when is_binary(value) do
    case value |> String.trim() |> String.split("://", parts: 2) do
      [scheme, rest] -> origin_address(scheme, rest)
      [bare] -> bare |> String.replace_suffix(".", "") |> Unicode.IDNA.host_to_ascii()
    end
  end

  def site_address(_value), do: {:error, :invalid_input}

  @doc """
  An email address with its domain in ACE form; the part before the last `@` stays as written.
  The lengths are counted in octets of what is sent: 64 before the `@`, 254 in all. A part before
  the `@` that is not ASCII is refused, as is a domain `host/1`'s rules refuse; a domain literal
  (`user@[192.0.2.1]`) is kept as written.

      email("user@bücher.de")      #=> {:ok, "user@xn--bcher-kva.de"}
      email("müller@bücher.de")    #=> {:error, :local_part}
      email("user@xn--zz.com")     #=> {:error, :punycode_invalid}
      email(nil)                   #=> {:error, :invalid_input}
  """
  @spec email(term()) :: {:ok, String.t()} | {:error, reason()}
  def email(value) when is_binary(value) do
    with {:ok, local, domain} <- value |> String.trim() |> split_address(),
         {:ok, ace} <- email_domain(domain) do
      sized(local, local <> "@" <> ace)
    end
  end

  def email(_value), do: {:error, :invalid_input}

  @doc """
  A host, an origin or a URL for a person to read: each label in Unicode where that is safe, and in
  its ACE form where it is not, so a look-alike such as the Cyrillic `аррӏе.com` stays visibly
  `xn--80ak6aa92e.com`. A value that cannot be read as a name is answered as it was given. An ASCII
  value with no `xn--` label is answered at once.

      display("xn--bcher-kva.de")              #=> "bücher.de"
      display("https://xn--bcher-kva.de:8443") #=> "https://bücher.de:8443"
      display("аррӏе.com:443")                 #=> "xn--80ak6aa92e.com:443"
  """
  @spec display(term()) :: term()
  def display(value) when is_binary(value) do
    case ascii?(value) and not String.contains?(String.downcase(value, :ascii), "xn--") do
      true -> value
      false -> shown(value, String.split(value, "://", parts: 2))
    end
  end

  def display(value), do: value

  @doc """
  A URL with its host in ACE form, for a client that only takes ASCII (`URI.new/1`, `:inet`). A
  URL with no byte over 127 is answered untouched, so the common case costs one scan.

      url("https://bücher.de/x.png")    #=> {:ok, "https://xn--bcher-kva.de/x.png"}
      url("https://example.com/a.png")  #=> {:ok, "https://example.com/a.png"}
      url("https://xn--zz.com/")        #=> {:ok, "https://xn--zz.com/"}
      url("https://a_b.bücher.de/")     #=> {:error, :disallowed}
  """
  @spec url(term()) :: {:ok, String.t()} | {:error, reason()}
  def url(value) when is_binary(value) do
    case ascii?(value) do
      true -> {:ok, value}
      false -> value |> URI.parse() |> url_host(value)
    end
  end

  def url(_value), do: {:error, :invalid_input}

  @doc "Whether `value` holds no byte over 127, so no conversion can change it but lowering its case."
  @spec ascii?(String.t()) :: boolean()
  def ascii?(<<>>), do: true
  def ascii?(<<byte, rest::binary>>) when byte < 128, do: ascii?(rest)
  def ascii?(_value), do: false

  @doc """
  The sentence a form shows for `reason`, untranslated (the `errors` domain), so it names no field
  and reads under the field's label as written.
  """
  @spec message(reason()) :: String.t()
  def message(:punycode_invalid),
    do: dgettext_noop("errors", "The part after xn-- is not valid Punycode.")

  def message(:punycode_overflow),
    do: dgettext_noop("errors", "The part after xn-- is not valid Punycode.")

  def message(:hyphen_violation),
    do:
      dgettext_noop(
        "errors",
        "A part of the name cannot start or end with a hyphen, or have hyphens as its third and fourth characters."
      )

  def message(:disallowed),
    do:
      dgettext_noop(
        "errors",
        "The name holds a character a domain name cannot have: use letters, digits, dots and hyphens."
      )

  def message(:empty_label),
    do: dgettext_noop("errors", "The name has an empty part, such as two dots in a row.")

  def message(:label_too_long),
    do: dgettext_noop("errors", "A part of the name is longer than 63 characters.")

  def message(:domain_too_long),
    do: dgettext_noop("errors", "The name is longer than 253 characters.")

  def message(:bidi),
    do:
      dgettext_noop(
        "errors",
        "The name mixes right-to-left and left-to-right letters in a way that reads in the wrong order."
      )

  def message(reason) when reason in [:context, :leading_combining_mark],
    do:
      dgettext_noop("errors", "The name holds a joining or combining mark where none may stand.")

  def message(:invalid_ip_address), do: dgettext_noop("errors", "This is not a valid IP address.")

  def message(:invalid_port),
    do: dgettext_noop("errors", "The port must be a number from 1 to 65535.")

  def message(:port), do: dgettext_noop("errors", "Leave out the port: write the host alone.")

  def message(:scheme),
    do: dgettext_noop("errors", "Leave out http:// or https://: write the host alone.")

  def message(:local_part),
    do:
      dgettext_noop(
        "errors",
        "The part before @ must be written in ASCII letters, digits and symbols."
      )

  def message(:local_part_too_long),
    do: dgettext_noop("errors", "The part before @ is longer than 64 characters.")

  def message(:address_too_long),
    do: dgettext_noop("errors", "The address is longer than 254 characters.")

  def message(:no_at), do: dgettext_noop("errors", "An email address needs an @.")

  def message(_reason), do: dgettext_noop("errors", "This is not a valid domain name.")

  defp without_scheme(value) do
    case String.contains?(value, "://") do
      true -> :scheme
      false -> String.replace_suffix(value, ".", "")
    end
  end

  defp ascii_host(:scheme), do: {:error, :scheme}

  defp ascii_host(value) do
    with {:ok, host} <- Unicode.IDNA.host_to_ascii(value) do
      bare(host, String.to_charlist(host))
    end
  end

  defp bare("[" <> _bracketed = host, _chars) do
    case host |> String.trim_leading("[") |> String.split("]") do
      [address, ""] -> {:ok, address}
      _with_port -> {:error, :port}
    end
  end

  defp bare(host, chars) do
    cond do
      match?({:ok, _address}, :inet.parse_strict_address(chars)) -> {:ok, host}
      String.contains?(host, ":") -> {:error, :port}
      String.ends_with?(host, ".") -> {:error, :empty_label}
      true -> {:ok, host}
    end
  end

  defp origin_address(scheme, rest) do
    {authority, tail} = split_authority(rest)

    with {:ok, host} <- Unicode.IDNA.host_to_ascii(authority) do
      {:ok, scheme <> "://" <> host <> tail}
    end
  end

  defp split_authority(rest) do
    case :binary.match(rest, ["/", "?", "#"]) do
      {at, _length} -> {binary_part(rest, 0, at), binary_part(rest, at, byte_size(rest) - at)}
      :nomatch -> {rest, ""}
    end
  end

  defp split_address(address) do
    case String.split(address, "@") do
      [_no_at] ->
        {:error, :no_at}

      parts ->
        {local, [domain]} = Enum.split(parts, -1)
        local_part(Enum.join(local, "@"), domain)
    end
  end

  defp local_part(local, domain) do
    case local != "" and ascii?(local) do
      true -> {:ok, local, domain}
      false -> {:error, :local_part}
    end
  end

  defp email_domain("[" <> _literal = domain), do: {:ok, domain}
  defp email_domain(domain), do: Unicode.IDNA.to_ascii(domain)

  defp sized(local, _address) when byte_size(local) > 64, do: {:error, :local_part_too_long}
  defp sized(_local, address) when byte_size(address) > 254, do: {:error, :address_too_long}
  defp sized(_local, address), do: {:ok, address}

  defp shown(value, [scheme, rest]) do
    {authority, tail} = split_authority(rest)

    case Unicode.IDNA.host_to_display(authority) do
      {:ok, host} -> scheme <> "://" <> host <> tail
      {:error, _not_a_name} -> value
    end
  end

  defp shown(value, [bare]) do
    case Unicode.IDNA.host_to_display(bare) do
      {:ok, host} -> host
      {:error, _not_a_name} -> value
    end
  end

  defp url_host(%URI{host: host} = uri, value) when is_binary(host) and host != "" do
    case ascii?(host) do
      true ->
        {:ok, value}

      false ->
        with {:ok, ace} <- Unicode.IDNA.host_to_ascii(host) do
          {:ok, URI.to_string(%URI{uri | host: ace})}
        end
    end
  end

  defp url_host(_uri, value), do: {:ok, value}
end
