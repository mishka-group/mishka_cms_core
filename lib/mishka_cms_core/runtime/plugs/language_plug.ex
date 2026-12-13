# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Plugs.LanguagePlug do
  @moduledoc """
  Sets the language of every request and sends a page address that is not the site's form of it
  to the one that is, through `Localize.Plug.PutLocale` and `Localize.Plug.LocalePrefix`, with the
  site's settings from `MishkaCmsCore.Runtime.LocaleRouting`.

      plug MishkaCmsCore.Runtime.Plugs.LanguagePlug, live_view: MishkaCmsWeb.RuntimeLive

  It goes after `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug`, which runs the site's redirect rules
  first, so a rule for `/en/old` wins over the language's 301.

  ## The rule

  `site.language_urls` (`MishkaCmsCore.Runtime.Languages.url_mode/1`) says how an address names a
  language, and only the first segment is ever read as one:

      # "prefix_others", the default: the address alone decides
      /blog        -> served in the first language, whatever the session or the browser says
      /ar/blog     -> served, and ar is remembered
      /en/blog     -> 301 /blog            (en is the first language)

      # "prefix_all"
      /ar/pricing  -> served, and ar is remembered
      /blog        -> 302 /ar/blog         (the remembered language, else the browser's, else the
                                            first; the first when the page has no edition in it)
      /no-lang     -> served in its page's own language, when a page is stored there

  A redirect keeps the query string. The primary language's prefix goes with a 301, which a
  browser may keep; an address with no language goes with a 302, since where it goes depends on the
  visitor, and carries the `vary` header of what was read.

  ## What Localize does not do, done here

    * An address a redirect rule rewrites (`conn.private[:mishka_cms_rewrite]`) is neither moved nor
      remembered: it serves another address's page where it stands.
    * A first segment that names one of the site's languages in another form than its address
      writes it — `/AR/about`, the alias `/ara/about` — is a 301 to `/ar/about`, so a page never has
      a second address. It is one hop: `/EN/blog` goes straight to `/blog` when the first language
      goes unprefixed.
    * The language is set for Localize and every Gettext backend through
      `MishkaCmsCore.Runtime.Languages.speak/1`, whose catalog match is memoized, and kept in
      `conn.assigns.site_language`.

  Only a `GET` or `HEAD` is redirected, as Localize does: a browser follows a redirect of any other
  method with a `GET`, so a `POST` to `/en/form` is answered where it is.

  ## Not a page

  A route Phoenix owns — `/admin/...`, `/api/...`, sign-in, an extension's pages — is never moved
  or remembered, even when an author stored a page at `/en/admin`: only a request routed to the
  `:live_view` that answers the CMS's catch-all is a page. It is read in the visitor's remembered
  language, else the browser's, else the site's first. The admin keeps its own,
  `MishkaCmsCore.Runtime.LocaleRouting.admin_session/1`.

  ## Asked in two places

  A live navigation inside an open socket never reaches a plug, so `MishkaCmsWeb.RuntimeLive` asks
  `target/3` the same question, after its redirect rules, for `<.link navigate>` and `push_patch`.
  """
  @behaviour Plug

  import Plug.Conn

  alias Localize.Plug.{LocalePrefix, PutLocale, PutSession}
  alias Localize.Routes.{Prefix, Request}
  alias MishkaCmsCore.Runtime.{Languages, LocaleRouting}

  @routing LocaleRouting
  @prefix [
    mode: {@routing, :url_mode},
    exists?: {@routing, :published?},
    unprefixed_locale: {@routing, :unprefixed_locale}
  ]

  @impl Plug
  def init(opts) do
    live_view = opts[:live_view] || raise ArgumentError, "#{inspect(__MODULE__)} needs :live_view"

    %{
      live_view: live_view,
      locale:
        PutLocale.init(
          from: {@routing, :locale_sources, [live_view]},
          supported: {@routing, :locales},
          default: {@routing, :default_locale},
          session_key: Languages.session(),
          content_language: true
        ),
      prefix: LocalePrefix.init(@prefix),
      session: PutSession.init(from: [:path_prefix, :default, :session])
    }
  end

  @impl Plug
  def call(%Plug.Conn{assigns: %{current_site: %{id: _id}}} = conn, opts) do
    conn = PutLocale.call(conn, opts.locale)

    if LocaleRouting.cms_route?(conn, opts.live_view),
      do: conn |> page(opts) |> speaking(),
      else: speaking(conn)
  end

  def call(conn, _opts), do: conn

  defp page(%Plug.Conn{private: %{mishka_cms_rewrite: _target}} = conn, _opts), do: conn

  defp page(conn, opts) do
    case written(conn.path_info, Request.from_conn(conn)) do
      {:moved, path} when conn.method in ["GET", "HEAD"] -> moved(conn, path)
      _written -> conn |> LocalePrefix.call(opts.prefix) |> remembered(opts.session)
    end
  end

  defp remembered(%Plug.Conn{halted: true} = conn, _opts), do: conn
  defp remembered(conn, opts), do: PutSession.call(conn, opts)

  defp speaking(%Plug.Conn{halted: true} = conn), do: conn

  defp speaking(conn) do
    case PutLocale.get_locale(conn) do
      %Localize.LanguageTag{} = tag ->
        :ok = Languages.speak(tag)
        assign(conn, :site_language, Localize.LanguageTag.to_string(tag))

      nil ->
        conn
    end
  end

  @doc """
  Where a live navigation to `segments` belongs: `{:serve, language}` to answer it where it is, or
  `{:redirect, path, status}` to send it to the site's form of its address — the question `call/2`
  answers for an HTTP request, through `Localize.Routes.Prefix.target/3`. `site` is the
  `{name, id}` pair; `visitor` the language the socket reads in, or `nil`.

      # site.languages ["en", "ar"], site.language_urls "prefix_others"
      target(["ar", "pricing"], {"localhost", id}, nil) #=> {:serve, "ar"}
      target(["en", "blog"], {"localhost", id}, nil)    #=> {:redirect, "/blog", 301}
      target(["AR", "blog"], {"localhost", id}, nil)    #=> {:redirect, "/ar/blog", 301}
      target(["EN", "blog"], {"localhost", id}, nil)    #=> {:redirect, "/blog", 301}

      # site.language_urls "prefix_all"
      target(["blog"], {"localhost", id}, "ar")         #=> {:redirect, "/ar/blog", 302}
  """
  @spec target([String.t()], {String.t(), String.t()}, String.t() | nil) ::
          {:serve, String.t()} | {:redirect, String.t(), 301 | 302}
  def target(segments, {name, id}, visitor) do
    request = %Request{path: path(segments), assigns: %{current_site: %{name: name, id: id}}}

    case written(segments, request) do
      {:moved, path} -> {:redirect, path, 301}
      :written -> prefix_target(request, Languages.remembered(visitor, id))
    end
  end

  defp prefix_target(request, visitor) do
    [primary | _others] = languages = LocaleRouting.locales(request)

    request.path
    |> Prefix.target(visitor,
      mode: LocaleRouting.url_mode(request),
      default: primary,
      supported: languages,
      exists?: &LocaleRouting.published?(request, &1, &2),
      unprefixed_locale: &LocaleRouting.unprefixed_locale(request, &1)
    )
    |> case do
      {:serve, tag} -> {:serve, Localize.LanguageTag.to_string(tag)}
      {:redirect, _path, _status} = redirect -> redirect
      {:error, _not_a_path} -> {:serve, primary}
    end
  end

  # A first segment naming one of the site's languages in a form other than its address's, moved
  # straight to where the site's form of the address goes: `/EN/blog` to `/blog` when en is the
  # unprefixed first language, never through `/en/blog`. Only the first segment is rewritten; the
  # others are the request's own, as sent.
  defp written([first | rest], request) do
    with {:ok, code} <- Languages.canonical(first),
         true <- code in LocaleRouting.locales(request),
         segment when segment != first <- Languages.segment(code) do
      {:moved, settled(path([segment | rest]), request)}
    else
      _written_or_not_a_language -> :written
    end
  end

  defp written([], _request), do: :written

  # A prefixed address is moved again only off the first language's prefix, a 301 that depends on
  # nobody's choice; one that names any other language is served where it is.
  defp settled(path, request) do
    case prefix_target(%{request | path: path}, nil) do
      {:redirect, unprefixed, 301} -> unprefixed
      _served -> path
    end
  end

  defp moved(conn, path) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn
    |> put_resp_header("location", path <> query)
    |> send_resp(301, "")
    |> halt()
  end

  defp path([]), do: "/"
  defp path(segments), do: "/" <> Enum.join(segments, "/")

  @doc """
  The language this connection is answering in, once `call/2` has run: what a runtime page's
  socket is handed (`MishkaCmsWeb.Router.runtime_session/1`) so it knows the language of a page
  whose address does not name one.
  """
  @spec spoken(Plug.Conn.t()) :: String.t() | nil
  def spoken(conn), do: conn.assigns[:site_language]
end
