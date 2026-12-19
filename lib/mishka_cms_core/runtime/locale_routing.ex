# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.LocaleRouting do
  @moduledoc """
  What only the CMS knows about a request's language, given to `Localize.Plug.PutLocale`,
  `Localize.Plug.LocalePrefix` and `Localize.Routes.Prefix.target/3` as functions of the request:
  the site's languages, its first one, its URL mode, which sources may decide, the Gettext backends
  its language is set on, and whether a page exists at an address. `MishkaCmsCore.Runtime.Plugs.LanguagePlug` wires them in; a host names none
  of them.

  The site is the request's `current_site` assign (`MishkaCmsCore.Runtime.Plugs.SiteLookupPlug`),
  so every answer is one ETS read of the settings cache or the routing table, and no query.

  ## Which sources decide

  A route the CMS answers under `"prefix_others"` reads the address alone (`[:path_prefix]`): `/blog`
  is the first language for a crawler, a cache and a shared link alike, so the response carries no
  `vary`. Under `"prefix_all"` the address, then the visitor's remembered language, then the
  browser's `accept-language` (`[:path_prefix, :session, :accept_language]`), so a first visit to
  `/blog` from an Arabic browser goes to `/ar/blog`. A route Phoenix owns — the admin, sign-in, an
  extension's own pages — reads the session and then the browser (`[:session, :accept_language]`);
  a dashboard page (`admin_route?/1`) still answers `content-language` in the admin's language,
  `admin_session/1`, the one its `<html lang>` names.
  A header asking for a language the site does not publish never becomes the locale: every source
  is matched against `locales/2`.
  """
  import Plug.Conn, only: [get_req_header: 2, get_session: 2]

  alias Localize.Routes.{Prefix, Request}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.{Languages, PageEditions}
  alias MishkaCmsCore.Runtime.States.WebRunTimeMetaDataState

  @page "Page"

  @doc """
  The sources `Localize.Plug.PutLocale` reads for `conn`, as the moduledoc says. `live_view` is the
  LiveView that answers the CMS's catch-all route; a route to any other is one Phoenix owns.
  """
  @spec locale_sources(Plug.Conn.t(), keyword(), module()) :: [atom()]
  def locale_sources(conn, _opts, live_view) do
    cond do
      not cms_route?(conn, live_view) -> [:session, :accept_language]
      url_mode(conn) == :prefix_all -> [:path_prefix, :session, :accept_language]
      true -> [:path_prefix]
    end
  end

  @doc """
  Whether `conn` is routed to `live_view`. Read from the route Phoenix matched before the pipeline
  ran, so no route is matched again.
  """
  @spec cms_route?(Plug.Conn.t(), module()) :: boolean()
  def cms_route?(%Plug.Conn{private: %{phoenix_live_view: {view, _opts, _session}}}, view),
    do: true

  def cms_route?(_conn, _live_view), do: false

  @doc """
  Whether `conn` is routed to a dashboard LiveView: one whose `live_session` takes its session from
  `admin_session/1`, given directly or in the list `ash_authentication_live_session` wraps. Such a
  page reads in the admin's language, not the visitor's. Read from the route Phoenix matched.
  """
  @spec admin_route?(Plug.Conn.t()) :: boolean()
  def admin_route?(%Plug.Conn{
        private: %{phoenix_live_view: {_view, _opts, %{extra: %{session: session}}}}
      }),
      do: names_admin_session?(session)

  def admin_route?(_conn), do: false

  defp names_admin_session?({__MODULE__, :admin_session, []}), do: true

  defp names_admin_session?({_module, _function, args}) when is_list(args),
    do: Enum.any?(args, &names_admin_session?/1)

  defp names_admin_session?(sessions) when is_list(sessions),
    do: Enum.any?(sessions, &names_admin_session?/1)

  defp names_admin_session?(_other), do: false

  @doc "The site's languages (`Languages.site/1`), for `Localize.Plug.PutLocale`'s `:supported`."
  @spec locales(Plug.Conn.t() | Request.t(), keyword()) :: [String.t()]
  def locales(request, _opts \\ []), do: request |> site_id() |> Languages.site()

  @doc """
  The Gettext backends a request's language is set on (`Languages.gettext_backends/0`), for
  `Localize.Plug.PutLocale`'s `:gettext`.
  """
  @spec gettext(Plug.Conn.t(), keyword()) :: [module()]
  def gettext(_conn, _opts), do: Languages.gettext_backends()

  @doc "The site's first language (`Languages.primary/1`), for `Localize.Plug.PutLocale`'s `:default`."
  @spec default_locale(Plug.Conn.t(), keyword()) :: {:ok, Localize.LanguageTag.t()} | :error
  def default_locale(conn, _opts) do
    case conn |> site_id() |> Languages.primary() |> Localize.validate_locale() do
      {:ok, tag} -> {:ok, tag}
      {:error, _not_a_language} -> :error
    end
  end

  @doc "The site's URL mode (`Languages.url_mode/1`) as `Localize.Plug.LocalePrefix` names it."
  @spec url_mode(Plug.Conn.t() | Request.t()) :: :prefix_others | :prefix_all
  def url_mode(request) do
    case request |> site_id() |> Languages.url_mode() do
      "prefix_all" -> :prefix_all
      _prefix_others -> :prefix_others
    end
  end

  @doc """
  Whether a page — only a page, never a layout or an error page — exists at `path` under `locale`'s
  prefix, for `Localize.Plug.LocalePrefix`'s `:exists?`.
  """
  @spec published?(Request.t(), String.t(), Localize.LanguageTag.t() | String.t()) :: boolean()
  def published?(request, path, locale) do
    case segment(locale) do
      nil ->
        false

      segment ->
        page?(WebRunTimeMetaDataState.resolve(prefixed(segment, path), site_name(request)))
    end
  end

  @doc """
  The language of the page stored at `path` with no prefix, or `nil` when none is, for
  `Localize.Plug.LocalePrefix`'s `:unprefixed_locale`: `/no-lang` keeps its address, in its own
  language.
  """
  @spec unprefixed_locale(Request.t(), String.t()) :: String.t() | nil
  def unprefixed_locale(request, path) do
    case WebRunTimeMetaDataState.resolve(path, site_name(request)) do
      {:ok, %{section: @page} = page, captured} ->
        PageEditions.language(page, captured, site_id(request))

      _no_page ->
        nil
    end
  end

  @doc """
  Whether a redirect rule rewrote the request (`MishkaCmsCore.Runtime.Redirects.redirect/2` marks
  it in `conn.assigns.mishka_cms_rewrite`), for `Localize.Plug.LocalePrefix`'s `:skip?`: the page
  it serves is another address's, so the address is neither moved nor given another language.
  """
  @spec rewritten?(Request.t()) :: boolean()
  def rewritten?(%Request{assigns: assigns}), do: Map.has_key?(assigns, :mishka_cms_rewrite)

  @doc """
  Where a live navigation to `segments` belongs: `{:serve, language}` to answer it where it is, or
  `{:redirect, path, status}` to send it to the site's form of its address, from
  `Localize.Routes.Prefix.target/3`: the question `MishkaCmsCore.Runtime.Plugs.LanguagePlug` asks
  for an HTTP request, asked by `MishkaCmsWeb.RuntimeLive` after its redirect rules. `site` is the
  `{name, id}` pair; `visitor` the language the socket reads in, or `nil`.

      # site.languages ["en", "ar"], site.language_urls "prefix_others"
      target(["ar", "pricing"], {"localhost", id}, nil) #=> {:serve, "ar"}
      target(["en", "blog"], {"localhost", id}, nil)    #=> {:redirect, "/blog", 301}
      target(["AR", "blog"], {"localhost", id}, nil)    #=> {:redirect, "/ar/blog", 301}

      # site.language_urls "prefix_all"
      target(["blog"], {"localhost", id}, "ar")         #=> {:redirect, "/ar/blog", 302}
  """
  @spec target([String.t()], {String.t(), String.t()}, String.t() | nil) ::
          {:serve, String.t()} | {:redirect, String.t(), 301 | 302}
  def target(segments, {name, id}, visitor) do
    request = %Request{
      path: "/" <> Enum.join(segments, "/"),
      assigns: %{current_site: %{name: name, id: id}}
    }

    [primary | _others] = languages = locales(request)

    request.path
    |> Prefix.target(visitor,
      mode: url_mode(request),
      default: primary,
      supported: languages,
      exists?: &published?(request, &1, &2),
      unprefixed_locale: &unprefixed_locale(request, &1)
    )
    |> case do
      {:serve, tag} -> {:serve, Localize.LanguageTag.to_string(tag)}
      {:redirect, _path, _status} = redirect -> redirect
      {:error, _not_a_path} -> {:serve, primary}
    end
  end

  @doc """
  The session a dashboard LiveView is given, for `live_session`'s `:session`: the admin's chosen
  language (`Languages.admin_session/0`) while it is still one of `Languages.admin_choices/2`, the
  site's first language once the site no longer offers it, and, before one is chosen, the best
  match of the browser's `accept-language` among those choices, else English. Nothing is written to
  the cookie; the topbar's language menu does that, so a language the site offers again is read
  again. The choices come from the settings cache: no query.

      live_session :admin, session: {MishkaCmsCore.Runtime.LocaleRouting, :admin_session, []}
  """
  @spec admin_session(Plug.Conn.t()) :: %{String.t() => String.t()}
  def admin_session(conn) do
    choices =
      Languages.admin_choices(site_id(conn),
        master: AdminSite.master?(conn.assigns[:current_user])
      )

    language = admin_language(get_session(conn, Languages.admin_session()), choices, conn)
    %{Languages.admin_session() => language}
  end

  defp admin_language(chosen, [first | _others] = choices, _conn) when is_binary(chosen) do
    if chosen in choices, do: chosen, else: first
  end

  defp admin_language(_none, choices, conn) do
    header = conn |> get_req_header("accept-language") |> Enum.join(",")

    case Localize.AcceptLanguage.best_match(header, supported: choices) do
      {:ok, tag} -> Localize.LanguageTag.to_string(tag)
      {:error, _no_match} -> hd(Languages.default())
    end
  end

  defp page?({:ok, %{section: @page}, _captured}), do: true
  defp page?(_not_a_page), do: false

  defp segment(%Localize.LanguageTag{} = tag),
    do: tag |> Localize.LanguageTag.to_string() |> segment()

  defp segment(code), do: Languages.segment(code)

  defp prefixed(segment, "/"), do: "/" <> segment
  defp prefixed(segment, path), do: "/" <> segment <> path

  defp site_id(%{assigns: %{current_site: %{id: id}}}), do: id
  defp site_id(_no_site), do: nil

  defp site_name(%{assigns: %{current_site: %{name: name}}}), do: name
  defp site_name(_no_site), do: nil
end
