# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Plugs.LanguagePlugTest do
  @moduledoc """
  Every request is answered in the language its address names, in either URL mode, a page address
  in another form than the site's is sent to the site's, and no request that is not a page is moved
  or remembered.

  `call/2` is given a conn the way the router hands it over: routed to the CMS's catch-all LiveView
  (`conn.private.phoenix_live_view`), or to one of Phoenix's own. `target/3` is the same question
  for a live navigation.
  """
  use MishkaCmsCore.DataCase, async: false

  import ExUnit.CaptureLog
  import Plug.Conn
  import Plug.Test

  alias MishkaCmsCore.Runtime.{Languages, LocaleRouting}
  alias MishkaCmsCore.Runtime.Plugs.LanguagePlug
  alias MishkaCmsCore.Runtime.States.{SiteState, WebRunTimeMetaDataState}
  alias MishkaCmsCore.Settings

  @moduletag :integration

  @cms MishkaCmsCore.Test.ActivityFeedHostLive
  @admin MishkaCmsCore.Test.KitUpgradeHostLive

  setup do
    site = site!(["en", "ar"])
    %{site: site, where: {site.name, site.id}}
  end

  defp site!(languages, mode \\ "prefix_others") do
    n = System.unique_integer([:positive])
    site = create_site!(name: "lang-plug-#{n}", host: "lang-plug-#{n}.test")
    :ok = SiteState.save(Map.take(site, [:id, :name, :host, :priority, :active, :master]))

    forget_settings(~w(site.languages site.language_urls), [site.id])
    {:ok, _} = Settings.put("site.languages", languages, site_id: site.id)
    {:ok, _} = Settings.put("site.language_urls", mode, site_id: site.id)

    on_exit(fn ->
      WebRunTimeMetaDataState.delete_by_site(site.name)
      SiteState.delete(site.id)
    end)

    site
  end

  defp route!(site, path, language \\ nil) do
    :ok =
      WebRunTimeMetaDataState.save(%{
        id: "#{path}-#{System.unique_integer([:positive])}",
        site: site.name,
        path: path,
        title: path,
        created_at: DateTime.utc_now(),
        section: "Page",
        priority: 0,
        language: language
      })
  end

  # A request the router handed to `view`: the CMS's catch-all unless said otherwise.
  defp request(site, path, opts \\ []) do
    opts[:method]
    |> Kernel.||(:get)
    |> conn(path)
    |> put_private(:phoenix_live_view, {opts[:view] || @cms, [], %{}})
    |> assign(:current_site, %{name: site.name, id: site.id})
    |> init_test_session(opts[:session] || %{})
    |> then(&Enum.reduce(opts[:headers] || [], &1, fn {k, v}, c -> put_req_header(c, k, v) end))
    |> LanguagePlug.call(LanguagePlug.init(live_view: @cms))
  end

  defp prefix_all!(site),
    do: {:ok, _} = Settings.put("site.language_urls", "prefix_all", site_id: site.id)

  defp location(conn), do: get_resp_header(conn, "location")

  # The redirect a browser follows: the same site, the address it was sent to.
  defp follow(site, to) do
    [path | query] = String.split(to, "?", parts: 2)
    request(site, if(query == [], do: path, else: path <> "?" <> hd(query)))
  end

  defp vary(conn), do: conn |> get_resp_header("vary") |> Enum.flat_map(&String.split(&1, ", "))

  describe "a site that leaves its first language unprefixed" do
    test "the first language's prefix is sent away for good, its query kept", %{site: site} do
      route!(site, "/:lang/blog")

      conn = request(site, "/en/blog?page=2&q=ash")

      assert conn.status == 301
      assert conn.halted
      assert location(conn) == ["/blog?page=2&q=ash"]
      assert location(request(site, "/en")) == ["/"]
    end

    test "an address that names no language is the first one, whatever is remembered or asked", %{
      site: site
    } do
      route!(site, "/:lang/blog")

      conn =
        request(site, "/blog",
          session: %{"site_language" => "ar"},
          headers: [{"accept-language", "ar"}]
        )

      refute conn.halted
      assert conn.assigns.site_language == "en"
      assert Languages.spoken() == "en"
      assert get_session(conn, Languages.session()) == "en"
      assert get_resp_header(conn, "content-language") == ["en"]
      assert vary(conn) == []
    end

    test "an address that names another language is served in it and remembered", %{site: site} do
      route!(site, "/:lang/pricing")

      conn = request(site, "/ar/pricing")

      refute conn.halted
      assert conn.assigns.site_language == "ar"
      assert get_session(conn, Languages.session()) == "ar"
      assert Gettext.get_locale(MishkaCmsCore.Gettext) == "ar"
      assert get_resp_header(conn, "content-language") == ["ar"]
      assert vary(conn) == []
    end

    test "a language no catalogue has is set as its tag, with no warning", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "ar", "fr"], site_id: site.id)
      route!(site, "/:lang/pricing")

      log =
        capture_log(fn ->
          conn = request(site, "/fr/pricing")

          assert conn.assigns.site_language == "fr"
          assert Languages.spoken() == "fr"
          assert Gettext.get_locale(MishkaCmsCore.Gettext) == "fr"
          assert Gettext.get_locale(MishkaCmsCore.Test.SiteGettext) == "fr"
        end)

      refute log =~ "Gettext locale"
    end

    test "a language a catalogue has is set as that catalogue's locale", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "pt-BR"], site_id: site.id)
      route!(site, "/:lang/pricing")

      conn = request(site, "/pt-br/pricing")

      assert conn.assigns.site_language == "pt-BR"
      assert Gettext.get_locale(MishkaCmsCore.Test.SiteGettext) == "pt_BR"
    end

    test "a segment that only looks like a language is not one", %{site: site} do
      route!(site, "/de/about")

      conn = request(site, "/de/about")

      refute conn.halted
      assert conn.assigns.site_language == "en"
    end
  end

  describe "a site that prefixes every language" do
    setup %{site: site} do
      prefix_all!(site)
      route!(site, "/:lang/blog")
      :ok
    end

    test "an address with no language goes to the remembered one, query kept", %{site: site} do
      conn = request(site, "/blog?page=2", session: %{"site_language" => "ar"})

      assert conn.status == 302
      assert location(conn) == ["/ar/blog?page=2"]
      assert "cookie" in vary(conn)
    end

    test "with nothing remembered or asked, to the first language", %{site: site} do
      assert location(request(site, "/blog")) == ["/en/blog"]
      assert location(request(site, "/")) == []
    end

    test "a remembered language the site no longer publishes in is passed over", %{site: site} do
      assert location(request(site, "/blog", session: %{"site_language" => "de"})) == ["/en/blog"]
    end

    test "a remembered language the page has no edition in falls back to the first", %{site: site} do
      route!(site, "/:lang/news", "en")

      assert location(request(site, "/news", session: %{"site_language" => "ar"})) == ["/en/news"]
    end

    test "a page stored without a language keeps its address, in its own language", %{site: site} do
      route!(site, "/no-lang", "ar")

      conn = request(site, "/no-lang")

      refute conn.halted
      assert conn.assigns.site_language == "ar"
      assert get_session(conn, Languages.session()) == "ar"
    end

    test "an address that names a language is never moved off it", %{site: site} do
      conn = request(site, "/ar/blog")

      refute conn.halted
      assert conn.assigns.site_language == "ar"
    end
  end

  # #202: the browser's language counts where a redirect may depend on the visitor.
  describe "the browser's language" do
    setup do
      site = site!(["en", "fr"], "prefix_all")
      route!(site, "/:lang/blog")
      %{fr: site}
    end

    test "decides a first visit under prefix_all, matched to the site's languages", %{fr: site} do
      conn = request(site, "/blog", headers: [{"accept-language", "fr-CA,fr;q=0.9,en;q=0.5"}])

      assert conn.status == 302
      assert location(conn) == ["/fr/blog"]
      assert "accept-language" in vary(conn)
    end

    test "a language the site does not publish is not taken", %{fr: site} do
      assert location(request(site, "/blog", headers: [{"accept-language", "de"}])) == [
               "/en/blog"
             ]
    end

    test "q=0, a garbage header and an empty one give the first language", %{fr: site} do
      for header <- ["fr;q=0", "not a header,,;;", ""] do
        assert location(request(site, "/blog", headers: [{"accept-language", header}])) ==
                 ["/en/blog"],
               header
      end
    end

    test "the visitor's own choice beats the browser's", %{fr: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "fr", "de"], site_id: site.id)

      conn =
        request(site, "/blog",
          session: %{"site_language" => "de"},
          headers: [{"accept-language", "fr"}]
        )

      assert location(conn) == ["/de/blog"]
    end

    test "never counts under prefix_others", %{fr: site} do
      {:ok, _} = Settings.put("site.language_urls", "prefix_others", site_id: site.id)

      conn = request(site, "/blog", headers: [{"accept-language", "fr"}])

      refute conn.halted
      assert conn.assigns.site_language == "en"
      assert vary(conn) == []
    end

    test "the same header on two sites is each site's answer", %{fr: fr} do
      other = site!(["he", "en"], "prefix_all")
      route!(other, "/:lang/blog")
      header = [{"accept-language", "fr,en;q=0.5"}]

      assert location(request(fr, "/blog", headers: header)) == ["/fr/blog"]
      assert location(request(other, "/blog", headers: header)) == ["/en/blog"]
      assert location(request(other, "/blog")) == ["/he/blog"]
    end
  end

  describe "the address the site writes" do
    test "a language written in another form is sent to the site's, once", %{site: site} do
      route!(site, "/:lang/about")

      for path <- ["/AR/about", "/ara/about", "/Ar/about"] do
        conn = request(site, path <> "?x=1")

        assert conn.status == 301, path
        assert location(conn) == ["/ar/about?x=1"], path
      end
    end

    test "the first language written in another form goes to its unprefixed address in one hop",
         %{
           site: site
         } do
      route!(site, "/:lang/blog")

      for {path, to} <- [
            {"/EN/blog?page=2&q=ash", "/blog?page=2&q=ash"},
            {"/eng/blog", "/blog"},
            {"/EN", "/"},
            {"/AR/blog", "/ar/blog"}
          ] do
        conn = request(site, path)

        assert conn.status == 301, path
        assert location(conn) == [to], path
        refute follow(site, to).status in [301, 302], path
      end

      prefix_all!(site)
      assert location(request(site, "/EN/blog?x=1")) == ["/en/blog?x=1"]
    end

    # A `Location` that starts with `//` or `/\\` is another host to a browser. Localize's prefix
    # plug wrote one before localize_web 1.8.0, and this plug answers the first language's 301
    # through it.
    test "the first language's 301 never leaves the site, and keeps the query", %{site: site} do
      route!(site, "/:lang/blog")

      for {path, to} <- [
            {"/en//evil.com", "/evil.com"},
            {"/en/\\evil.com", "/evil.com"},
            {"/en/%5Cevil.com", "/%5Cevil.com"},
            {"/en/%2F%2Fevil.com", "/%2F%2Fevil.com"},
            {"/AR//evil.com", "/ar/evil.com"},
            {"/en//evil.com?next=x", "/evil.com?next=x"}
          ] do
        conn = request(site, path)

        assert conn.status == 301, path
        assert location(conn) == [to], path
      end

      prefix_all!(site)

      for path <- ["/en//evil.com", "/en/\\evil.com", "/AR//evil.com"],
          to <- location(request(site, path)) do
        refute String.starts_with?(to, ["//", "/\\"]), inspect({path, to})
        assert %URI{host: nil, scheme: nil} = URI.parse(to), inspect({path, to})
      end
    end

    test "the one hop never leaves the site, whatever the path holds, and keeps the query as sent",
         %{site: site} do
      route!(site, "/:lang/blog")

      for mode <- ["prefix_others", "prefix_all"],
          path <- [
            "/EN//evil.com",
            "/EN/%2F%2Fevil.com",
            "/EN/%5Cevil.com",
            "/EN/%2F%5Cevil.com",
            "/EN/%2Fevil.com/x",
            "/EN/blog?next=//evil.com"
          ] do
        {:ok, _} = Settings.put("site.language_urls", mode, site_id: site.id)
        conn = request(site, path)

        assert conn.status == 301, inspect({mode, path})
        assert [to] = location(conn)
        assert String.starts_with?(to, "/"), inspect({mode, path, to})
        refute String.starts_with?(to, "//"), inspect({mode, path, to})
        refute String.starts_with?(to, "/\\"), inspect({mode, path, to})
        assert %URI{host: nil, scheme: nil} = URI.parse(to), inspect({mode, path, to})
      end

      assert location(request(site, "/EN/blog?next=//evil.com")) == ["/en/blog?next=//evil.com"]
    end

    test "only a GET or a HEAD is redirected", %{site: site} do
      route!(site, "/:lang/form")

      for path <- ["/en/form", "/AR/form"] do
        conn = request(site, path, method: :post)

        refute conn.halted, path
        assert location(conn) == [], path
      end

      assert request(site, "/en/form", method: :head).status == 301
    end

    test "an address a rule rewrites stays where it is, and is not remembered", %{site: site} do
      prefix_all!(site)
      route!(site, "/:lang/blog")

      conn =
        :get
        |> conn("/blog?page=2")
        |> put_private(:phoenix_live_view, {@cms, [], %{}})
        |> assign(:mishka_cms_rewrite, "/en/blog/hello")
        |> assign(:current_site, %{name: site.name, id: site.id})
        |> init_test_session(%{})
        |> LanguagePlug.call(LanguagePlug.init(live_view: @cms))

      refute conn.halted
      assert location(conn) == []
      assert get_session(conn, Languages.session()) == nil
    end
  end

  describe "a route Phoenix owns" do
    # A page published at `/en/admin/dashboard` would otherwise take the dashboard down with it.
    test "is never moved, in either mode", %{site: site} do
      route!(site, "/en/admin/dashboard")
      route!(site, "/:lang/robots.txt")

      for mode <- ["prefix_others", "prefix_all"], path <- ["/admin/dashboard", "/robots.txt"] do
        {:ok, _} = Settings.put("site.language_urls", mode, site_id: site.id)

        conn = request(site, path, view: @admin, headers: [{"accept-language", "ar"}])

        refute conn.halted, "#{mode} #{path}"
        assert location(conn) == [], "#{mode} #{path}"
      end
    end

    test "reads the remembered language, then the browser's, and remembers neither", %{site: site} do
      conn = request(site, "/admin/dashboard", view: @admin, session: %{"site_language" => "ar"})

      assert conn.assigns.site_language == "ar"
      assert get_session(conn, Languages.session()) == "ar"
      assert Gettext.get_locale(MishkaCmsCore.Gettext) == "ar"

      conn = request(site, "/admin/dashboard", view: @admin, headers: [{"accept-language", "ar"}])

      assert conn.assigns.site_language == "ar"
      assert get_session(conn, Languages.session()) == nil
      assert "accept-language" in vary(conn)

      conn = request(site, "/admin/dashboard", view: @admin)

      assert conn.assigns.site_language == "en"
    end
  end

  # THE DASHBOARD READS IN THE ADMIN'S LANGUAGE, so its response says so: `<html lang>` and
  # `content-language` name the same one, whatever the visitor reads the site in. The route is the
  # test router's own, so its `live_session` is the one `ash_authentication_live_session` built.
  describe "a dashboard page" do
    @dashboard "/admin/dashboard/runtime/translations"

    defp dashboard(site, opts) do
      %{phoenix_live_view: {view, _action, route_opts, live_session}} =
        Phoenix.Router.route_info(MishkaCmsCore.TestRouter, "GET", @dashboard, "localhost")

      :get
      |> conn(@dashboard)
      |> put_private(:phoenix_live_view, {view, route_opts, live_session})
      |> assign(:current_site, %{name: site.name, id: site.id})
      |> init_test_session(opts[:session] || %{})
      |> then(&Enum.reduce(opts[:headers] || [], &1, fn {k, v}, c -> put_req_header(c, k, v) end))
      |> LanguagePlug.call(LanguagePlug.init(live_view: @cms))
    end

    test "answers content-language ar to an ar admin whose visitor language is en", %{site: site} do
      conn =
        dashboard(site,
          session: %{Languages.admin_session() => "ar", Languages.session() => "en"}
        )

      assert get_resp_header(conn, "content-language") == ["ar"]
      assert conn.assigns.site_language == "en"
    end

    test "answers content-language en to an en admin whose visitor language is ar", %{site: site} do
      conn =
        dashboard(site,
          session: %{Languages.admin_session() => "en", Languages.session() => "ar"},
          headers: [{"accept-language", "ar"}]
        )

      assert get_resp_header(conn, "content-language") == ["en"]
      assert conn.assigns.site_language == "ar"
    end

    test "with no admin choice, the browser's among the admin's languages", %{site: site} do
      conn = dashboard(site, headers: [{"accept-language", "ar"}])
      assert get_resp_header(conn, "content-language") == ["ar"]

      conn = dashboard(site, session: %{Languages.session() => "ar"})
      assert get_resp_header(conn, "content-language") == ["en"]
    end

    test "is never moved", %{site: site} do
      route!(site, "/en/admin/dashboard/runtime/translations")
      prefix_all!(site)

      conn = dashboard(site, headers: [{"accept-language", "ar"}])

      refute conn.halted
      assert location(conn) == []
    end

    test "a route Phoenix owns outside the dashboard keeps the visitor's", %{site: site} do
      conn =
        request(site, "/sign-in",
          view: @admin,
          session: %{Languages.admin_session() => "en", Languages.session() => "ar"}
        )

      assert get_resp_header(conn, "content-language") == ["ar"]
    end
  end

  test "a request with no site is not this module's business" do
    conn =
      :get
      |> conn("/admin/dashboard")
      |> init_test_session(%{})
      |> LanguagePlug.call(LanguagePlug.init(live_view: @cms))

    refute conn.halted
    refute conn.assigns[:site_language]
  end

  test "init/1 refuses to start without the CMS's LiveView" do
    assert_raise ArgumentError, ~r/:live_view/, fn -> LanguagePlug.init([]) end
  end

  describe "LocaleRouting.target/3, for a live navigation" do
    test "the same answers as an HTTP request", %{site: site, where: where} do
      route!(site, "/:lang/blog")

      assert LocaleRouting.target(["ar", "blog"], where, nil) == {:serve, "ar"}
      assert LocaleRouting.target(["en", "blog"], where, "ar") == {:redirect, "/blog", 301}
      assert LocaleRouting.target(["blog"], where, "ar") == {:serve, "en"}
      assert LocaleRouting.target(["AR", "blog"], where, nil) == {:redirect, "/ar/blog", 301}
      assert LocaleRouting.target(["EN", "blog"], where, nil) == {:redirect, "/blog", 301}
      assert LocaleRouting.target(["zz", "blog"], where, nil) == {:serve, "en"}

      prefix_all!(site)

      assert LocaleRouting.target(["blog"], where, "ar") == {:redirect, "/ar/blog", 302}
      assert LocaleRouting.target(["blog"], where, "de") == {:redirect, "/en/blog", 302}
      assert LocaleRouting.target(["nothing"], where, nil) == {:serve, "en"}
    end

    test "a live navigation is never sent off the site", %{site: site, where: where} do
      route!(site, "/:lang/blog")

      for segments <- [["en", "", "evil.com"], ["en", "\\evil.com"], ["AR", "", "evil.com"]] do
        assert {:redirect, to, 301} = LocaleRouting.target(segments, where, nil)
        refute String.starts_with?(to, ["//", "/\\"]), inspect({segments, to})
        assert %URI{host: nil, scheme: nil} = URI.parse(to), inspect({segments, to})
      end
    end

    test "the site's order decides which language goes unprefixed", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["ar", "en"], site_id: site.id)
      where = {site.name, site.id}

      assert LocaleRouting.target(["ar", "blog"], where, nil) == {:redirect, "/blog", 301}
      assert LocaleRouting.target(["en", "blog"], where, nil) == {:serve, "en"}
      assert LocaleRouting.target(["blog"], where, "en") == {:serve, "ar"}
    end
  end
end
