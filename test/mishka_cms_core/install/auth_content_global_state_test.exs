# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.AuthContentGlobalStateTest do
  @moduledoc """
  The sign-in content tests of `MishkaCmsCore.Install.StarterContent.ensure_auth!/1` that write a
  setting and read it back, turn the test flag off, or register an event plugin: what a site's
  languages and URL mode make of the pages and the words, the job a `Site :create` enqueues, and the
  events around a run. Each writes on a site of its own.

  Not async: the `:env_test?` flag, the settings cache and the event plugins are the node's. The
  rest of the sign-in content's tests are in the async `MishkaCmsCore.Install.AuthContentTest`.
  """
  use MishkaCmsCore.DataCase, async: false

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  import MishkaCmsCore.Test.AuthContent

  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.{Layout, Page, Site, Translation, Translations}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker
  alias MishkaCmsCore.Settings

  @moduletag :global_state

  require Ash.Query

  setup do
    name = "auth#{System.unique_integer([:positive])}"
    site = create_site!(name: name, host: "#{name}.test", active: true)
    cache!(site)
    %{site: site}
  end

  describe "ensure_auth!/1" do
    test "a flow page links to its siblings in the language it answers in", %{site: site} do
      publish!(site, ["en", "ar"])
      StarterContent.ensure_auth!(site)
      module = compiled!(page_at(site, "/:lang/auth"), site, "Page")

      html = page_html(module, site, "ar")

      assert html =~ ~s(id="auth-sign-in-form")
      assert html =~ ~s(href="/ar/auth/register")
      assert html =~ ~s(href="/ar/auth/forgot-password")
      assert html =~ ~s(href="/ar/auth/magic-link")

      # The first language unprefixed, the site's default — or prefixed like the others.
      assert page_html(module, site, "en") =~ ~s(href="/auth/register")

      {:ok, _} = Settings.put("site.language_urls", "prefix_all", site_id: site.id)
      forget_settings(~w(site.language_urls), [site.id])

      assert page_html(module, site, "en") =~ ~s(href="/en/auth/register")
    end
  end

  describe "the Arabic words" do
    test "a site publishing in ar gets a row for every word the layout and the pages ask for", %{
      site: site
    } do
      publish!(site, ["en", "ar"])

      report = StarterContent.ensure_auth!(site)
      seeded = ar_rows(site)

      assert report.translations == map_size(seeded) + map_size(rows_in(site, "en"))

      asked =
        [auth_layout(site) | auth_pages(site)]
        |> Enum.flat_map(&sources/1)
        |> Enum.flat_map(&Translations.keys/1)
        |> Enum.uniq()

      assert asked != []

      for key <- asked do
        assert is_binary(seeded[key]) and seeded[key] != "" and seeded[key] != key,
               "no Arabic for #{inspect(key)}"
      end
    end

    test "a row the site holds keeps its value on a second run", %{site: site} do
      publish!(site, ["en", "ar"])
      StarterContent.ensure_auth!(site)

      row = ar_row!(site, "Sign in")

      row
      |> Ash.Changeset.for_update(:master_update, %{value: "الدخول إلى الموقع"},
        authorize?: false
      )
      |> Ash.update!()

      assert StarterContent.ensure_auth!(site).translations == 0
      assert ar_row!(site, "Sign in").value == "الدخول إلى الموقع"
    end

    # THE CODE'S WORDS TOO: the rate-limit texts, the strength labels and the quotes live in the
    # pages' events and helpers, and Remove unused must not take them.
    test "every word seeded is in use, so Remove unused lists none of them", %{site: site} do
      publish!(site, ["en", "ar"])
      StarterContent.ensure_auth!(site)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      seeded = ar_rows(site)
      used = Translations.used_keys(site.id)

      for key <- ["Too short", "Strong", "Try again in %{count} minutes.", "Owner · Pão & Sal"] do
        assert Map.has_key?(seeded, key), "#{key} is not seeded"
      end

      for {key, _value} <- seeded, do: assert(key in used, "#{key} is listed as unused")
      assert Translations.unused_ids(master, site.id) == []
    end

    # ANY MIX OF LANGUAGES: built-in words are written for each language that has them, and every
    # other one is served the English, in its own address, until its rows are filled in.
    test "a site publishing in fr, ru, ar and en gets Arabic words only, and every language its pages",
         %{site: site} do
      publish!(site, ["fr", "ru", "ar", "en"])

      report = StarterContent.ensure_auth!(site)

      assert report.translations == map_size(ar_rows(site)) + map_size(rows_in(site, "en"))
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

    test "a site that gains ar later is given the words it is missing", %{site: site} do
      StarterContent.ensure_auth!(site)
      publish!(site, ["en", "ar"])

      assert StarterContent.ensure_auth!(site).translations > 0
      assert ar_row!(site, "Welcome back").value == "مرحبًا بعودتك"
    end
  end

  describe "a site created in the admin" do
    # A SITE THAT WRITES ITS SIGN-IN CONTENT INLINE writes the starter too, which no master here can
    # keep a logo for: it says so in the log.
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
  end

  # Reports what it heard, and how much of the site's sign-in content was written by then.
  defmodule BeforeAuthPages do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "runtime:site:before_auth_pages"

    @impl true
    def call(payload, _meta) do
      send(
        self(),
        {:before_auth_pages, payload,
         MishkaCmsCore.Install.AuthContentGlobalStateTest.held(payload.site_id)}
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
        {:after_auth_pages, payload,
         MishkaCmsCore.Install.AuthContentGlobalStateTest.held(payload.site_id)}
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

  defp ar_rows(site), do: rows_in(site, "ar")

  # Rows with a value only: saving a page registers an empty row for every word it asks for.
  defp rows_in(site, language) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and language == ^language and not is_nil(value))
    |> Ash.read!(authorize?: false, page: false)
    |> Map.new(&{&1.key, &1.value})
  end

  defp ar_row!(site, key) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and language == "ar" and key == ^key)
    |> Ash.read_one!(authorize?: false)
  end
end
