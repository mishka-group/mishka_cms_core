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

  The rules are Localize's (`Localize.Plug.LocalePrefix`, `Localize.Routes.Prefix.target/3`), in
  the site's URL mode, `site.language_urls`: under `"prefix_others"` `/en/blog` is a 301 to
  `/blog` and `/blog` is the first language whatever the visitor chose; under `"prefix_all"`
  `/blog` is a 302 to the visitor's language (the first when the page has no edition in it), and
  `/no-lang` is served in its stored page's language. A redirect keeps the query, only a `GET` or
  `HEAD` is redirected, and a prefixed language is remembered in the session.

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

  ## Not a page

  A route Phoenix owns — `/admin/...`, `/api/...`, sign-in, an extension's pages — is never moved
  or remembered, even when an author stored a page at `/en/admin`: only a request routed to the
  `:live_view` that answers the CMS's catch-all is a page. It is read in the visitor's remembered
  language, else the browser's, else the site's first. The admin keeps its own,
  `MishkaCmsCore.Runtime.LocaleRouting.admin_session/1`, and a dashboard page
  (`MishkaCmsCore.Runtime.LocaleRouting.admin_route?/1`) answers `content-language` in it, the
  language its `<html lang>` names, whatever the visitor's is.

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

    cond do
      LocaleRouting.cms_route?(conn, opts.live_view) -> conn |> page(opts) |> speaking()
      LocaleRouting.admin_route?(conn) -> conn |> speaking() |> admin_language()
      true -> speaking(conn)
    end
  end

  def call(conn, _opts), do: conn

  defp admin_language(conn) do
    language = conn |> LocaleRouting.admin_session() |> Languages.admin()

    tag =
      case Languages.canonical(language) do
        {:ok, canonical} -> canonical
        :error -> language
      end

    put_resp_header(conn, "content-language", tag)
  end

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
      :written -> prefix_target(request, visitor)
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

  # `Prefix.split/2` reads `/AR`, `/ara` as ar and Localize serves them where they stand; here a
  # first segment that is not `url_segment/1` of the language it names is moved to the page's
  # address in it, `Prefix.path/3`, in one hop: `/EN/blog` to `/blog` when en goes unprefixed.
  defp written([first | _rest] = segments, request) do
    [primary | _others] = languages = LocaleRouting.locales(request)
    options = [mode: LocaleRouting.url_mode(request), default: primary, supported: languages]

    with {:ok, {%Localize.LanguageTag{} = tag, rest}} <- Prefix.split(path(segments), languages),
         {:ok, segment} when segment != first <- Localize.LanguageTag.url_segment(tag),
         {:ok, address} <- Prefix.path(rest, tag, options) do
      {:moved, address}
    else
      _written_or_not_a_language -> :written
    end
  end

  defp written([], _request), do: :written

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
