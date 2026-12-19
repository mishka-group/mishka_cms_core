# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Plugs.LanguagePlug do
  @moduledoc """
  Sets the language of every request and sends a page address that is not the site's form of it
  to the one that is: `Localize.Plug.PutLocale`, `Localize.Plug.LocalePrefix` and
  `Localize.Plug.PutSession`, with each site's languages, URL mode and pages from
  `MishkaCmsCore.Runtime.LocaleRouting`.

      plug MishkaCmsCore.Runtime.Plugs.LanguagePlug, live_view: MishkaCmsWeb.RuntimeLive

  It goes after `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug`, whose redirect rules run first, so a
  rule for `/en/old` wins over the language's 301. The rules are Localize's; what the plug adds:

    * Only a request routed to `:live_view`, the CMS's catch-all, is a page that may be moved and
      whose language is remembered. A route Phoenix owns is read in the visitor's language, and a
      dashboard page answers `content-language` in the admin's (`LocaleRouting.admin_session/1`).
    * An address a redirect rule rewrote (`conn.assigns.mishka_cms_rewrite`) is left where it is
      and not remembered.
    * The language is set for Localize and for the core's and the site's Gettext backends by
      `Localize.Plug.PutLocale` (`gettext: {LocaleRouting, :gettext}`). A language with no catalog
      is set as its canonical tag (`gettext_locale: :always`), as
      `MishkaCmsCore.Runtime.Languages.speak/1` does, so Gettext names it and answers each word
      untranslated. It is also kept in `conn.assigns.site_language` (`spoken/1`).

  A live navigation never reaches a plug, so `MishkaCmsWeb.RuntimeLive` asks
  `MishkaCmsCore.Runtime.LocaleRouting.target/3` after its redirect rules.
  """
  @behaviour Plug

  import Plug.Conn

  alias Localize.Plug.{LocalePrefix, PutLocale, PutSession}
  alias MishkaCmsCore.Runtime.{Languages, LocaleRouting}

  @impl Plug
  def init(opts) do
    live_view = opts[:live_view] || raise ArgumentError, "#{inspect(__MODULE__)} needs :live_view"

    %{
      live_view: live_view,
      locale:
        PutLocale.init(
          from: {LocaleRouting, :locale_sources, [live_view]},
          supported: {LocaleRouting, :locales},
          default: {LocaleRouting, :default_locale},
          gettext: {LocaleRouting, :gettext},
          gettext_locale: :always,
          session_key: Languages.session(),
          content_language: true
        ),
      prefix:
        LocalePrefix.init(
          mode: {LocaleRouting, :url_mode},
          exists?: {LocaleRouting, :published?},
          unprefixed_locale: {LocaleRouting, :unprefixed_locale},
          skip?: {LocaleRouting, :rewritten?}
        ),
      session: PutSession.init(from: [:path_prefix, :default, :session])
    }
  end

  @impl Plug
  def call(%Plug.Conn{assigns: %{current_site: %{id: _id}}} = conn, opts) do
    conn
    |> PutLocale.call(opts.locale)
    |> route(opts)
    |> spoken_in()
  end

  def call(conn, _opts), do: conn

  defp route(conn, opts) do
    cond do
      LocaleRouting.cms_route?(conn, opts.live_view) ->
        conn |> LocalePrefix.call(opts.prefix) |> remembered(opts.session)

      LocaleRouting.admin_route?(conn) ->
        put_resp_header(conn, "content-language", admin_language(conn))

      true ->
        conn
    end
  end

  defp admin_language(conn) do
    language = conn |> LocaleRouting.admin_session() |> Languages.admin()

    case Languages.canonical(language) do
      {:ok, canonical} -> canonical
      :error -> language
    end
  end

  defp remembered(%Plug.Conn{halted: true} = conn, _opts), do: conn
  defp remembered(%Plug.Conn{assigns: %{mishka_cms_rewrite: _to}} = conn, _opts), do: conn
  defp remembered(conn, opts), do: PutSession.call(conn, opts)

  defp spoken_in(conn) do
    case PutLocale.get_locale(conn) do
      %Localize.LanguageTag{} = tag ->
        assign(conn, :site_language, Localize.LanguageTag.to_string(tag))

      nil ->
        conn
    end
  end

  @doc """
  The language this connection is answering in, once `call/2` has run: what a runtime page's
  socket is handed (`MishkaCmsWeb.Router.runtime_session/1`) so it knows the language of a page
  whose address does not name one.
  """
  @spec spoken(Plug.Conn.t()) :: String.t() | nil
  def spoken(conn), do: conn.assigns[:site_language]
end
