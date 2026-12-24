# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.AdminLanguageTest do
  @moduledoc """
  The language an admin reads the dashboard in, and the line under every admin page.

  The language is chosen in the topbar's user menu, kept in the session by
  `MishkaCmsCoreWeb.AdminLanguageController`, and spoken by `MishkaCmsCore.Layouts.Nav` on every
  admin page: English until one is chosen. The menu offers the site's own languages and English.

  This suite's backend marks a message the locale has no translation for with `"[<locale>] "`, so a
  word read in a language other than English shows as `"[ar] Sign out"`.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.{EventCannotRun, LanguagesHostLive}

  @home "/admin/dashboard"
  @pages "/admin/dashboard/runtime/pages"

  setup %{conn: conn} do
    SiteState.clear()
    :ok = Swoosh.TestAssertions.set_swoosh_global()

    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    MishkaCmsCore.DataCase.forget_settings(~w(site.languages), [site.id])
    {:ok, _} = Settings.put("site.languages", ["ar", "de"], site_id: site.id)

    :persistent_term.put(:mishka_installed, true)
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    conn =
      conn
      |> on_localhost()
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, true)
      |> AshAuthentication.Plug.Helpers.store_in_session(create_user_with_permissions!(["*"]))

    {:ok, conn: conn, site: site}
  end

  defp on_localhost(conn) do
    conn
    |> Map.put(:host, "localhost")
    |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
  end

  defp close(view) do
    render_async(view, 5_000)
    ref = Process.monitor(view.pid)
    GenServer.stop(view.pid, :normal)
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}
  end

  defp choose(conn, params), do: put(conn, "/admin/language", params)

  defp attach_languages_handler do
    parent = self()
    handler = "admin-languages-#{inspect(make_ref())}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :admin_languages, :refreshed],
        fn _event, measurements, metadata, _config ->
          send(parent, {:admin_languages_refreshed, metadata, measurements})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  describe "the user menu" do
    test "the account chip is the avatar and the email, with no chevron, and still opens the menu",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, @home)

      assert has_element?(view, "#topbar-user-trigger [data-role='user-email']")
      refute has_element?(view, "#topbar-user-trigger .hero-chevron-down")
      assert has_element?(view, "#topbar-user-trigger[phx-click*='topbar-user']")
      assert has_element?(view, "#topbar-user form#admin-sign-out-form[action='/auth/sign-out']")
    end

    # ONE PRESS SIGNS OUT: the menu's Sign out is the DELETE the sign-out page's own form sends, with
    # the CSRF token a form carries, so it asks nothing first.
    test "Sign out is one press: a DELETE of the sign-out route with the form's token", %{
      conn: conn
    } do
      {:ok, view, html} = live(conn, @home)

      assert has_element?(view, "#admin-sign-out-form input[name='_method'][value='delete']")
      assert has_element?(view, "#admin-sign-out-form button#admin-sign-out[type='submit']")

      [token] =
        html
        |> LazyHTML.from_document()
        |> LazyHTML.query("#admin-sign-out-form input[name='_csrf_token']")
        |> LazyHTML.attribute("value")

      close(view)

      signed_out =
        conn |> recycle() |> on_localhost() |> delete("/auth/sign-out", %{"_csrf_token" => token})

      assert redirected_to(signed_out) == "/"
      assert get_session(signed_out, "user_token") == nil
    end

    test "offers the site's languages and English, with English chosen until one is", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, @home)

      for code <- ["ar", "de", "en"] do
        assert has_element?(view, "#admin-language-form button#admin-language-#{code}")
      end

      assert has_element?(view, "#admin-language-en[aria-current='true']")
      refute has_element?(view, "#admin-language-ar[aria-current='true']")
      assert has_element?(view, "#admin-language-form input[name='return_to'][value='#{@home}']")
      assert has_element?(view, "#topbar-user #admin-sign-out-form", "Sign out")

      assert has_element?(
               view,
               "#topbar-account-settings[href='/admin/dashboard/settings?tab=preferences']"
             )

      close(view)
    end

    test "lists two, the chosen one among them, and the rest behind Show more", %{conn: conn} do
      {:ok, view, _html} = live(conn, @home)

      for code <- ["ar", "en"],
          do: refute(has_element?(view, "#admin-language-rest #admin-language-#{code}"))

      assert has_element?(view, "#admin-language-rest #admin-language-de")
      assert has_element?(view, "#admin-language-more")
      assert view |> element("#admin-language-more") |> render() |> unmarked() =~ "Show 1 more"
      assert has_element?(view, "#admin-language-less.hidden")
      close(view)
    end
  end

  describe "choosing a language" do
    test "keeps it, goes back to the page, and the dashboard reads in it", %{conn: conn} do
      conn = choose(conn, %{"language" => "ar", "return_to" => @pages})

      assert redirected_to(conn) == @pages
      assert get_session(conn, Languages.admin_session()) == "ar"

      {:ok, view, _html} = conn |> recycle() |> on_localhost() |> live(@home)

      assert has_element?(view, "#admin-language-ar[aria-current='true']")
      assert has_element?(view, "#topbar-user #admin-sign-out-form", "[ar] Sign out")
      assert has_element?(view, "#admin-language-form", "[ar] Language")
      close(view)
    end

    test "keeps it while web:request:admin_language_chosen cannot run", %{conn: conn} do
      EventCannotRun.stub!("web:request:admin_language_chosen")

      conn = choose(conn, %{"language" => "ar", "return_to" => @pages})

      assert redirected_to(conn) == @pages
      assert get_session(conn, Languages.admin_session()) == "ar"
    end

    test "keeps nothing for a language the site does not offer", %{conn: conn} do
      conn = choose(conn, %{"language" => "xx", "return_to" => @pages})

      assert redirected_to(conn) == @pages
      assert get_session(conn, Languages.admin_session()) == nil
    end

    test "sends anything but an admin page back to the dashboard", %{conn: conn} do
      for return_to <- [
            "https://elsewhere.example/admin/x",
            "//elsewhere.example/admin",
            "/admin//elsewhere.example",
            "/en/about",
            nil
          ] do
        conn = choose(conn, %{"language" => "de", "return_to" => return_to})

        assert redirected_to(conn) == @home
      end
    end

    # #202: a first dashboard visit reads the browser's language among the admin's choices.
    test "before one is chosen, the browser's language among the choices", %{conn: conn} do
      {:ok, view, _html} =
        conn |> Plug.Conn.put_req_header("accept-language", "de,en;q=0.5") |> live(@home)

      assert has_element?(view, "#admin-language-de[aria-current='true']")
      assert has_element?(view, "#topbar-user #admin-sign-out-form", "[de] Sign out")
      close(view)

      {:ok, view, _html} =
        conn |> Plug.Conn.put_req_header("accept-language", "ja") |> live(@home)

      assert has_element?(view, "#admin-language-en[aria-current='true']")
      close(view)
    end

    test "a chosen language wins over the browser's", %{conn: conn} do
      conn = choose(conn, %{"language" => "ar", "return_to" => @home})

      {:ok, view, _html} =
        conn
        |> recycle()
        |> on_localhost()
        |> Plug.Conn.put_req_header("accept-language", "de")
        |> live(@home)

      assert has_element?(view, "#admin-language-ar[aria-current='true']")
      close(view)
    end

    test "a site admin reads in their site's choices only; a master in every allowed one", %{
      site: site
    } do
      MishkaCmsCore.DataCase.forget_settings(~w(site.allowed_languages), [nil])
      {:ok, _} = Settings.put("site.allowed_languages", ["ar", "de", "en", "ja"])

      tenant = create_user_with_permissions!(["*"], site_id: site.id)

      tenant_conn =
        build_conn()
        |> on_localhost()
        |> Plug.Test.init_test_session(%{})
        |> AshAuthentication.Plug.Helpers.store_in_session(tenant)

      {:ok, view, _html} =
        tenant_conn |> Plug.Conn.put_req_header("accept-language", "ja") |> live(@home)

      refute has_element?(view, "#admin-language-ja")
      assert has_element?(view, "#admin-language-en[aria-current='true']")
      close(view)

      master_conn =
        choose(
          build_conn()
          |> on_localhost()
          |> Plug.Test.init_test_session(%{})
          |> Plug.Conn.put_session(:master_mode, true)
          |> AshAuthentication.Plug.Helpers.store_in_session(create_user_with_permissions!(["*"])),
          %{"language" => "ja", "return_to" => @home}
        )

      assert get_session(master_conn, Languages.admin_session()) == "ja"
    end

    test "a language the site stops offering falls back to its first on the next page", %{
      conn: conn,
      site: site
    } do
      MishkaCmsCore.DataCase.forget_settings(~w(site.allowed_languages), [nil])
      conn = choose(conn, %{"language" => "ar", "return_to" => @home})
      {:ok, _} = Settings.put("site.languages", ["de"], site_id: site.id)

      conn = conn |> recycle() |> on_localhost() |> get(@home)

      assert Plug.Conn.get_resp_header(conn, "content-language") == ["de"]
      assert html_response(conn, 200) =~ "[de] Sign out"

      {:ok, view, _html} = conn |> recycle() |> on_localhost() |> live(@home)

      assert has_element?(view, "#admin-language-de[aria-current='true']")
      refute has_element?(view, "#admin-language-ar")
      assert has_element?(view, "#topbar-user #admin-sign-out-form", "[de] Sign out")
      close(view)
    end

    test "an open page reloads once the site stops offering its language", %{
      conn: conn,
      site: site
    } do
      MishkaCmsCore.DataCase.forget_settings(~w(site.allowed_languages), [nil])
      conn = choose(conn, %{"language" => "ar", "return_to" => @home})
      {:ok, view, _html} = conn |> recycle() |> on_localhost() |> live(@pages)
      attach_languages_handler()

      {:ok, _} = Settings.put("site.languages", ["ar", "de", "fr"], site_id: site.id)
      assert_receive {:admin_languages_refreshed, %{languages: languages}, %{count: 4}}
      assert "fr" in languages
      assert has_element?(view, "#admin-language-fr")

      {:ok, _} = Settings.put("site.languages", ["de"], site_id: site.id)
      {to, _flash} = assert_redirect(view)
      assert URI.parse(to).path == @pages
    end

    test "an open page that shows the languages hears of a change, of its site and of another", %{
      conn: conn,
      site: site
    } do
      {:ok, view, _html} = live(conn, "/_languages")
      attach_languages_handler()

      {:ok, _} = Settings.put("site.languages", ["ar", "de", "fr"], site_id: site.id)
      assert_receive {:admin_languages_refreshed, %{view: LanguagesHostLive}, _count}
      assert has_element?(view, "#site-languages[data-heard='#{site.id}']", "fr")
      assert has_element?(view, "#menu-fr")

      other = Ecto.UUID.generate()
      :ok = Languages.changed(other)
      assert has_element?(view, "#site-languages[data-heard='#{other}']", "fr")
      close(view)
    end

    test "an open page with no clause for it, or no handle_info at all, stays as it is", %{
      conn: conn,
      site: site
    } do
      {:ok, pages, _html} = live(conn, @pages)
      {:ok, still, _html} = live(conn, "/_languages/still")
      attach_languages_handler()

      {:ok, _} = Settings.put("site.languages", ["ar", "de", "fr"], site_id: site.id)

      for {page, menu} <- [{pages, "#admin-language-fr"}, {still, "#menu-fr"}] do
        view = page.module
        assert_receive {:admin_languages_refreshed, %{view: ^view}, _count}
        assert has_element?(page, menu)
        close(page)
      end
    end

    @tag :capture_log
    test "a mistake in what a page does with it is not hidden", %{conn: conn, site: site} do
      Process.flag(:trap_exit, true)
      {:ok, view, _html} = live(conn, "/_languages?broken=true")
      ref = Process.monitor(view.pid)

      :ok = Languages.changed(site.id)

      assert_receive {:DOWN, ^ref, :process, _pid, {error, _stacktrace}}
      assert %FunctionClauseError{function: :whole} = error
    end

    test "leaves the visitor's language alone", %{conn: conn} do
      conn =
        conn
        |> Plug.Conn.put_session(Languages.session(), "de")
        |> choose(%{"language" => "ar", "return_to" => @home})

      assert get_session(conn, Languages.session()) == "de"
      assert get_session(conn, Languages.admin_session()) == "ar"
    end
  end

  describe "the line under every page" do
    test "is the copyright and the credit to Mishka CMS on the core's pages", %{conn: conn} do
      {:ok, view, _html} = live(conn, @home)

      assert has_element?(
               view,
               "#admin-footer a[href='https://mishka.tools/cms'][target='_blank'][rel~='noopener']",
               "Mishka CMS"
             )

      footer = render(element(view, "#admin-footer"))
      assert footer =~ "© #{MishkaCmsCore.Layouts.copyright_years()}"
      assert footer =~ "Powered by"
      close(view)
    end
  end

  describe "MishkaCmsCore.Layouts.copyright_years/1" do
    test "is the first year alone during that year" do
      assert MishkaCmsCore.Layouts.copyright_years(~D[2026-03-01]) == "2026"
    end

    test "runs from the first year to the current one afterwards" do
      assert MishkaCmsCore.Layouts.copyright_years(~D[2027-01-01]) == "2026-2027"
      assert MishkaCmsCore.Layouts.copyright_years(~D[2031-12-31]) == "2026-2031"
    end

    test "defaults to today" do
      assert MishkaCmsCore.Layouts.copyright_years() ==
               MishkaCmsCore.Layouts.copyright_years(Date.utc_today())
    end
  end
end
