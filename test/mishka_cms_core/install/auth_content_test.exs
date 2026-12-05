# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.AuthContentTest do
  @moduledoc """
  The sign-in content every site is given — `MishkaCmsCore.Install.StarterContent.ensure_auth!/1`
  and the job a `Site :create` enqueues for it, `MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker`'s
  `"provision"` — written on a site of each test's own: what it writes beside a held page or layout,
  in each language, for a renamed or missing site, and the events around it.

  What one install holds, and the events its pages answer, is read in
  `MishkaCmsCore.Install.AuthPagesTest`, which installs it once for all its tests.

  `async: false` — the `:env_test?` flag, `SiteState` and the settings cache are process-global.
  """
  use MishkaCmsCore.DataCase, async: false

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  import MishkaCmsCore.Test.AuthContent

  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.{Layout, Page, Site, Translation, Translations}
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker
  alias MishkaCmsCore.Settings

  require Ash.Query

  setup do
    name = "auth#{System.unique_integer([:positive])}"
    site = create_site!(name: name, host: "#{name}.test", active: true)
    cache!(site)
    %{site: site}
  end

  describe "ensure_auth!/1" do
    test "a flow page links to its siblings in the language it answers in", %{site: site} do
      publish!(site, ["en", "fa"])
      StarterContent.ensure_auth!(site)
      module = compiled!(page_at(site, "/:lang/auth"), site, "Page")

      html = page_html(module, site, "fa")

      assert html =~ ~s(id="auth-sign-in-form")
      assert html =~ ~s(href="/fa/auth/register")
      assert html =~ ~s(href="/fa/auth/forgot-password")
      assert html =~ ~s(href="/fa/auth/magic-link")

      # The first language unprefixed, the site's default — or prefixed like the others.
      assert page_html(module, site, "en") =~ ~s(href="/auth/register")

      {:ok, _} = Settings.put("site.language_urls", "prefix_all", site_id: site.id)
      forget_settings(~w(site.language_urls), [site.id])

      assert page_html(module, site, "en") =~ ~s(href="/en/auth/register")
    end

    # A TOKEN THIS APPLICATION SIGNED IS CARRIED ON, into the links and the form action; a stranger's
    # string is dropped at the door.

    test "a page the site already holds at one of these addresses is left alone", %{site: site} do
      held = create_page!(site_id: site.id, name: "Ours", path: "/:lang/auth")

      report = StarterContent.ensure_auth!(site)

      assert [%{path: "/:lang/auth"}] = report.skipped_pages
      refute "/:lang/auth" in report.pages
      assert length(report.pages) == map_size(roles()) - 1
      assert page_at(site, "/:lang/auth").id == held.id
    end

    test "the pages hang on a layout the site already holds at the auth address", %{site: site} do
      held = create_layout!(site_id: site.id, name: "Sign-in frame", path: "/layouts/auth")

      report = StarterContent.ensure_auth!(site)

      assert report.layouts == []
      assert report.layout_id == held.id
      for page <- auth_pages(site), do: assert(page.layout_id == held.id)
    end

    test "takes a site id, and raises for a site that is not there", %{site: site} do
      assert StarterContent.ensure_auth!(site.id).pages != []
      assert_raise ArgumentError, fn -> StarterContent.ensure_auth!(Ash.UUID.generate()) end
    end

    test "ensure_auth/1 answers a site that is gone instead of raising", %{site: site} do
      assert {:error, :site_not_found} = StarterContent.ensure_auth(Ash.UUID.generate())
      assert {:ok, %{layouts: ["auth"]}} = StarterContent.ensure_auth(site.id)
    end
  end

  # THE MASTER SIGN-IN LASTS FOR ITS OWN PAGE: a visitor who opened it and then opens the site's
  # sign-in link page asks the site's accounts, and the link is mailed to the site's account.
  describe "the sign-in link page after the master sign-in" do
    setup %{site: site} do
      StarterContent.ensure_auth!(site)

      :ok =
        SiteState.save(%{
          id: site.id,
          name: site.name,
          host: site.host,
          priority: 0,
          active: true,
          master: true
        })

      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      SettingsState.put(nil, "security.magic_link_per_ip", %{"value" => 1_000_000})
      :ok
    end

    test "mails a site account its link", %{site: site} do
      buyer = create_user!(site_id: site.id)

      master_page = visit(site, "/auth?master_user=true", %{})
      assert Ash.PlugHelpers.get_tenant(master_page) == nil

      site_page = visit(site, "/auth/magic-link", Plug.Conn.get_session(master_page))
      tenant = page_tenant(site_page)
      assert tenant == site.id

      module = compiled!(page_at(site, "/:lang/auth/magic-link"), site, "Page")
      email = to_string(buyer.email)

      {:noreply, _socket} =
        module.handle_event(
          "request_magic_link",
          %{"user" => %{"email" => email}},
          socket(site, %{}, tenant)
        )

      Swoosh.TestAssertions.assert_email_sent(to: email)
    end

    test "still mails a master its link when the page asks for the master accounts", %{
      site: site
    } do
      master = create_user!()

      master_page = visit(site, "/auth/magic-link?master_user=true", %{})
      tenant = page_tenant(master_page)
      assert tenant == nil

      module = compiled!(page_at(site, "/:lang/auth/magic-link"), site, "Page")
      email = to_string(master.email)

      {:noreply, _socket} =
        module.handle_event(
          "request_magic_link",
          %{"user" => %{"email" => email}},
          socket(site, %{}, tenant)
        )

      Swoosh.TestAssertions.assert_email_sent(to: email)
    end
  end

  describe "the Persian words" do
    test "a site publishing in fa gets a row for every word the layout and the pages ask for", %{
      site: site
    } do
      publish!(site, ["en", "fa"])

      report = StarterContent.ensure_auth!(site)
      seeded = fa_rows(site)

      assert report.translations == map_size(seeded)

      asked =
        [auth_layout(site) | auth_pages(site)]
        |> Enum.flat_map(&sources/1)
        |> Enum.flat_map(&Translations.keys/1)
        |> Enum.uniq()

      assert asked != []

      for key <- asked do
        assert is_binary(seeded[key]) and seeded[key] != "" and seeded[key] != key,
               "no Persian for #{inspect(key)}"
      end
    end

    test "a site that does not publish in fa gets none", %{site: site} do
      assert StarterContent.ensure_auth!(site).translations == 0
      assert fa_rows(site) == %{}
    end

    test "a row the site holds keeps its value on a second run", %{site: site} do
      publish!(site, ["en", "fa"])
      StarterContent.ensure_auth!(site)

      row = fa_row!(site, "Sign in")

      row
      |> Ash.Changeset.for_update(:master_update, %{value: "ورود به سایت"}, authorize?: false)
      |> Ash.update!()

      assert StarterContent.ensure_auth!(site).translations == 0
      assert fa_row!(site, "Sign in").value == "ورود به سایت"
    end

    # THE CODE'S WORDS TOO: the rate-limit texts, the strength labels and the quotes live in the
    # pages' events and helpers, and Remove unused must not take them.
    test "every word seeded is in use, so Remove unused lists none of them", %{site: site} do
      publish!(site, ["en", "fa"])
      StarterContent.ensure_auth!(site)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      seeded = fa_rows(site)
      used = Translations.used_keys(site.id)

      for key <- ["Too short", "Strong", "Try again in 1 minute.", "Owner · Pão & Sal"] do
        assert Map.has_key?(seeded, key), "#{key} is not seeded"
      end

      for {key, _value} <- seeded, do: assert(key in used, "#{key} is listed as unused")
      assert Translations.unused_ids(master, site.id) == []
    end

    # ANY MIX OF LANGUAGES: built-in words are written for each language that has them, and every
    # other one is served the English, in its own address, until its rows are filled in.
    test "a site publishing in fr, ru, fa and en gets Persian words only, and every language its pages",
         %{site: site} do
      publish!(site, ["fr", "ru", "fa", "en"])

      report = StarterContent.ensure_auth!(site)

      assert report.translations == map_size(fa_rows(site))
      assert report.translations > 0
      assert rows_in(site, "fr") == %{} and rows_in(site, "ru") == %{}

      sign_in = compiled!(page_at(site, "/:lang/auth"), site, "Page")

      for {language, register} <- [{"fr", "/auth/register"}, {"ru", "/ru/auth/register"}] do
        html = page_html(sign_in, site, language)
        assert html =~ "Welcome back"
        assert html =~ ~s(href="#{register}")
      end
    end

    # NO LANGUAGE ON THE PAGE (the builder's canvas draws it without one): the links take the site's
    # primary language, never a fixed one.
    test "the links fall back to the site's primary language", %{site: site} do
      publish!(site, ["ru", "en"])
      {:ok, _} = Settings.put("site.language_urls", "prefix_all", site_id: site.id)
      forget_settings(~w(site.language_urls), [site.id])
      StarterContent.ensure_auth!(site)

      sign_in = compiled!(page_at(site, "/:lang/auth"), site, "Page")

      assert page_html(sign_in, site, nil) =~ ~s(href="/ru/auth/register")
    end

    test "a site that gains fa later is given the words it is missing", %{site: site} do
      StarterContent.ensure_auth!(site)
      publish!(site, ["en", "fa"])

      assert StarterContent.ensure_auth!(site).translations > 0
      assert fa_row!(site, "Welcome back").value == "خوش برگشتید"
    end
  end

  describe "a site created in the admin" do
    # THE JOB WRITES THE STARTER TOO, which no master here can keep a logo for: it says so in the log
    # and goes on to the sign-in pages, which is what these assert.
    @describetag :capture_log

    test "enqueues its sign-in pages" do
      jobs_off()
      site = created_site!()

      assert_enqueued(
        worker: SiteRuntimeWorker,
        queue: :maintenance,
        args: provision(site),
        meta: %{slug: "site_provision:#{site.id}"}
      )
    end

    test "enqueues nothing when the caller writes them itself" do
      jobs_off()
      site = created_site!(%{auth_pages: :inline})

      refute_enqueued(worker: SiteRuntimeWorker, args: %{"site_id" => site.id})
    end

    test "enqueues nothing under the test flag" do
      site = created_site!()

      refute_enqueued(worker: SiteRuntimeWorker, args: %{"site_id" => site.id})
    end

    # A RENAME WAITING BESIDE IT TAKES A SLOT OF ITS OWN, and does not replace the provision's args.
    test "keeps the job when the site is renamed before it runs" do
      jobs_off()
      site = created_site!()

      renamed = %{name: "renamed#{System.unique_integer([:positive])}"}

      site
      |> Ash.Changeset.for_update(:update, renamed, authorize?: false)
      |> Ash.update!()

      assert_enqueued(worker: SiteRuntimeWorker, args: provision(site))

      assert_enqueued(
        worker: SiteRuntimeWorker,
        args: %{"transition" => "rename", "site_id" => site.id}
      )
    end

    test "the job writes the sign-in content", %{site: site} do
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert length(auth_pages(site)) == map_size(roles())
      assert auth_layout(site)
    end

    test "the job queues the site's JS build, under the name it has now", %{site: site} do
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert_enqueued(
        worker: MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker,
        args: %{"data" => %{"type" => "js", "site_id" => site.id, "site_name" => site.name}}
      )

      renamed = %{site | name: "renamed#{System.unique_integer([:positive])}"}
      cache!(renamed)
      assert :ok = perform_job(SiteRuntimeWorker, provision(site))

      assert_enqueued(
        worker: MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker,
        args: %{"data" => %{"type" => "js", "site_id" => site.id, "site_name" => renamed.name}}
      )
    end

    test "the job for a site that is gone is cancelled" do
      gone = %{id: Ash.UUID.generate(), name: "gone"}

      assert {:cancel, :site_not_found} = perform_job(SiteRuntimeWorker, provision(gone))
    end
  end

  # Reports what it heard, and how much of the site's sign-in content was written by then.
  defmodule BeforeAuthPages do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "runtime:site:before_auth_pages"

    @impl true
    def call(payload, _meta) do
      send(
        self(),
        {:before_auth_pages, payload, MishkaCmsCore.Install.AuthContentTest.held(payload.site_id)}
      )

      {:reply, payload}
    end
  end

  defmodule AfterAuthPages do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "runtime:site:after_auth_pages"

    @impl true
    def call(payload, _meta) do
      send(
        self(),
        {:after_auth_pages, payload, MishkaCmsCore.Install.AuthContentTest.held(payload.site_id)}
      )

      {:reply, payload}
    end
  end

  describe "events" do
    setup do
      plugin!(BeforeAuthPages, "runtime:site:before_auth_pages")
      plugin!(AfterAuthPages, "runtime:site:after_auth_pages")
    end

    test "runtime:site:before_auth_pages is heard before anything is written, with the site", %{
      site: site
    } do
      StarterContent.ensure_auth!(site)

      assert_received {:before_auth_pages, payload, held}
      assert payload == %{site_id: site.id, site_name: site.name}
      assert held == %{layouts: 0, pages: 0}
    end

    test "runtime:site:after_auth_pages is heard once it is written, with the report and the site",
         %{site: site} do
      report = StarterContent.ensure_auth!(site)

      assert_received {:after_auth_pages, payload, held}
      assert payload == Map.put(report, :site_id, site.id)
      assert held == %{layouts: 1, pages: map_size(roles())}
    end

    test "both are heard on a run that finds everything written", %{site: site} do
      StarterContent.ensure_auth!(site)
      assert_received {:before_auth_pages, _payload, _held}
      assert_received {:after_auth_pages, _payload, _held}

      report = StarterContent.ensure_auth!(site)

      assert_received {:before_auth_pages, %{site_id: site_id}, %{pages: pages}}
      assert site_id == site.id
      assert pages == map_size(roles())
      assert_received {:after_auth_pages, payload, _held}
      assert payload == Map.put(report, :site_id, site.id)
      assert report.pages == []
    end
  end

  @doc false
  def held(site_id) do
    %{
      layouts: site_id |> rows_of(Layout) |> Enum.count(&(&1.path == "/layouts/auth")),
      pages: site_id |> rows_of(Page) |> Enum.count(&(&1.section == "auth"))
    }
  end

  defp rows_of(site_id, resource) do
    resource
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site_id)
    |> Ash.read!(authorize?: false, page: [limit: 50])
    |> Map.fetch!(:results)
  end

  defp plugin!(module, event) do
    {:ok, _} =
      MishkaInstaller.Event.Event.write(%{
        name: module,
        event: event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = MishkaInstaller.Event.EventHandler.do_compile(event, :start, false)
    on_exit(fn -> MishkaInstaller.Event.Event.unregister(:name, module, false) end)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp provision(site) do
    %{
      "site_id" => site.id,
      "site_name" => site.name,
      "old_name" => site.name,
      "transition" => "provision"
    }
  end

  defp jobs_off do
    Application.put_env(:mishka_cms_core, :env_test?, false)
    on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)
  end

  defp created_site!(context \\ %{}) do
    name = "auth-new#{System.unique_integer([:positive])}"

    site =
      Site
      |> Ash.Changeset.for_create(:create, %{name: name, host: "#{name}.test"},
        authorize?: false,
        context: context
      )
      |> Ash.create!()

    on_exit(fn -> SiteState.delete(site.id) end)
    site
  end

  defp publish!(site, languages) do
    {:ok, _setting} =
      Settings.put("site.languages", languages, site_id: site.id, category: "general")

    forget_settings(~w(site.languages), [site.id])
  end

  # A request for `path` on the site's host through `SiteLookupPlug`, with `session` from the last.
  defp visit(site, path, session) do
    :get
    |> Plug.Test.conn(path)
    |> Map.put(:req_headers, [{"host", site.host}])
    |> Plug.Test.init_test_session(session)
    |> Plug.Conn.fetch_query_params()
    |> MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.call(%{})
  end

  # The tenant the page's socket is opened with, as the CMS's live session hands it.
  defp page_tenant(conn),
    do: AshAuthentication.Phoenix.LiveSession.generate_session(conn, :mishka_cms_core)["tenant"]

  defp fa_rows(site), do: rows_in(site, "fa")

  # Rows with a value only: saving a page registers an empty row for every word it asks for.
  defp rows_in(site, language) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and language == ^language and not is_nil(value))
    |> Ash.read!(authorize?: false, page: false)
    |> Map.new(&{&1.key, &1.value})
  end

  defp fa_row!(site, key) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and language == "fa" and key == ^key)
    |> Ash.read_one!(authorize?: false)
  end
end
