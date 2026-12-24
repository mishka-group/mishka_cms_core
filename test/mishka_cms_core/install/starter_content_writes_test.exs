# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.StarterContentWritesTest do
  @moduledoc """
  What `MishkaCmsCore.Install.StarterContent.seed!/2` writes, each test on a master site of its own:
  the options a caller steers it with, a second run, a row the site already holds, a site that is
  not the master or is made in the admin, and the sign-in content rewritten over the starter's.

  What one seeded site holds and draws is read in `MishkaCmsCore.Install.StarterContentTest`, which
  seeds its sites once for all its tests.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Install.StarterContent

  alias MishkaCmsCore.Runtime.{
    Component,
    ErrorPage,
    Layout,
    Media,
    Page,
    PageProvision,
    Seo,
    Stylesheet
  }

  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  require Ash.Query

  # THE SITE IS THE MASTER, because the logo lives in the master's media library and a first install
  # has no other kind. The files go to a folder of this test's own, never to `priv/static`.
  setup do
    dir = Path.join(System.tmp_dir!(), "starter_media_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      File.rm_rf(dir)
    end)

    name = "starter#{System.unique_integer([:positive])}"
    %{site: create_site!(name: name, host: "#{name}.test", active: true, master: true)}
  end

  describe "the tagline" do
    setup do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
    end

    test "a new site gets a sample tagline, and its home titles and describes itself with it", %{
      site: site
    } do
      {:ok, _} = Settings.put("site.title", "Acme", site_id: site.id)
      StarterContent.seed!(site)

      tagline = Settings.get("site.tagline", nil, site.id)
      assert is_binary(tagline) and tagline != ""

      head = home_head(site)
      assert head.title == "Acme · " <> tagline
      assert head.description == tagline
    end

    test "a site's own tagline is kept, and with none the home leaves no dangling separator", %{
      site: site
    } do
      {:ok, _} = Settings.put("site.title", "Acme", site_id: site.id)
      {:ok, _} = Settings.put("site.tagline", "Hand-made bread", site_id: site.id)
      StarterContent.seed!(site)

      assert Settings.get("site.tagline", nil, site.id) == "Hand-made bread"
      assert home_head(site).title == "Acme · Hand-made bread"

      {:ok, _} = Settings.put("site.tagline", "", site_id: site.id)
      head = home_head(site)

      assert head.title == "Home · Acme"
      assert head.description == nil
    end
  end

  defp home_head(site) do
    home = one(Page, site)
    layout = one(Layout, site)

    Seo.head(
      %{
        title: home.title,
        description: home.description,
        image: nil,
        type: "website",
        url: "https://starter.test/en",
        language: "en",
        tags: [],
        schema: [],
        vars: %{},
        site_id: site.id
      },
      base: "https://starter.test",
      layers: [layout.seo_tags, home.seo_tags]
    )
  end

  # THE MASTER'S PICTURE, whichever site draws it: a dev site is not the master, and a second logo in
  # its own library would be a file nobody asked for.
  test "a site that is not the master draws the master's logo and stores none of its own", %{
    site: master
  } do
    StarterContent.seed!(master)
    [logo] = rows(Media, master)

    name = "other#{System.unique_integer([:positive])}"
    other = create_site!(name: name, host: "#{name}.test", active: true)

    report = StarterContent.seed!(other)

    assert report.media == []
    assert rows(Media, other) == []
    assert [^logo] = rows(Media, master)

    attr = Enum.find(component(other, "site-header").attrs, &(&1.name == "logo"))
    assert attr.opts["default"] == logo.relative_path
    assert page(other, "/:lang").template =~ ~s(src="#{logo.relative_path}")
  end

  test "raises for a site that is not the master when there is no master", %{site: site} do
    Ecto.Adapters.SQL.query!(
      MishkaCmsCore.Repo,
      "UPDATE sites SET master = false WHERE id = $1",
      [
        Ecto.UUID.dump!(site.id)
      ]
    )

    assert_raise ArgumentError, ~r/no master site/, fn -> StarterContent.seed!(site.id) end
    assert rows(Media, site) == []
  end

  # For the dev seeds: an Error Page seeded before the entry existed gets it, after its own.
  test "ensure_offline_entry adds the offline page to an Error Page without one, once", %{
    site: site
  } do
    assert StarterContent.ensure_offline_entry(site) == :no_error_page

    StarterContent.seed!(site)
    page = one(ErrorPage, site)
    kept = Enum.reject(page.error_pages, &(&1.status == :offline))

    page
    |> Ash.Changeset.for_update(:update, %{error_pages: kept}, tenant: site.id, authorize?: false)
    |> Ash.update!()

    assert StarterContent.ensure_offline_entry(site.id) == :added
    assert Enum.map(one(ErrorPage, site).error_pages, & &1.status) == [404, 500, :offline]

    assert StarterContent.ensure_offline_entry(site) == :held
    assert Enum.map(one(ErrorPage, site).error_pages, & &1.status) == [404, 500, :offline]
  end

  # RUN AGAIN, IT WRITES NOTHING. The dev seeds run this on every reseed and the installer may be
  # pressed twice; a row found by its name is left exactly as it is, edits and all.
  test "a second run adds nothing and keeps an edited row", %{site: site} do
    StarterContent.seed!(site)

    header = component(site, "site-header")

    header
    |> Ash.Changeset.for_update(:update, %{description: "Rewritten by the admin"},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.update!()

    report = StarterContent.seed!(site)

    assert report.pages == []
    assert report.media == []
    assert report.components == []
    assert report.layouts == []
    assert report.stylesheets == []
    assert report.error_pages == []

    assert length(rows(Page, site)) == 1
    assert length(rows(Media, site)) == 1
    assert length(rows(Component, site)) == 2

    assert component(site, "site-header").description == "Rewritten by the admin"
  end

  # A HELD ADDRESS IS NOT AN ERROR. A site already answering at `/:lang` keeps whatever it answers
  # with, and the rest of the starter content is still written — left to `Ash.create!` that was a
  # raise in the middle of the run and a half-provisioned site for good.
  test "a page the site already has at the home address is left alone", %{site: site} do
    create_page!(site_id: site.id, name: "Ours", path: "/:lang")

    report = StarterContent.seed!(site)

    assert report.pages == []
    assert [%{path: "/:lang"}] = report.skipped_pages
    assert Enum.sort(report.components) == ["site-footer", "site-header"]
    assert [%{name: "ours"}] = rows(Page, site)
  end

  # A SITE AN ADMIN ADDS LATER IS DRAWN IN THE SAME FRAME as the first one: its `"provision"` job
  # writes the starter beside the sign-in pages, and a job that runs twice writes nothing twice.
  describe "a site created in the admin" do
    setup do
      name = "admin-made#{System.unique_integer([:positive])}"

      site =
        MishkaCmsCore.Runtime.Site
        |> Ash.Changeset.for_create(:create, %{name: name, host: "#{name}.test"},
          authorize?: false
        )
        |> Ash.create!()

      on_exit(fn -> MishkaCmsCore.Runtime.States.SiteState.delete(site.id) end)

      %{made: site}
    end

    defp provision!(site) do
      assert :ok =
               MishkaCmsCore.Runtime.Workers.SiteRuntimeWorker.perform(%Oban.Job{
                 args: %{
                   "transition" => "provision",
                   "site_id" => site.id,
                   "site_name" => site.name,
                   "old_name" => site.name
                 }
               })
    end

    test "gets the theme, the header, the footer, the layout and the home page", %{
      made: made
    } do
      provision!(made)

      assert names(Stylesheet, made) == ["site-theme"]
      assert names(Component, made) == ["site-footer", "site-header"]
      assert names(Layout, made) == ["auth", "site-main"]

      home = page(made, "/:lang")
      assert home.section == "starter"
      assert home.layout_id == MishkaCmsCore.Runtime.SiteLayout.layout_id(made.id)
      assert home.template =~ "up and running"

      # BESIDE THE SIGN-IN PAGES THE JOB HAS ALWAYS WRITTEN.
      assert Enum.count(rows(Page, made), &(&1.section == "auth")) == 8
    end

    test "draws the master's logo and stores none of its own", %{site: master, made: made} do
      provision!(made)

      assert rows(Media, made) == []
      [logo] = rows(Media, master)

      attr = Enum.find(component(made, "site-header").attrs, &(&1.name == "logo"))
      assert attr.opts["default"] == logo.relative_path
    end

    test "writes nothing twice when the job runs again", %{made: made} do
      provision!(made)
      before = Enum.map([Stylesheet, Component, Layout, Page, ErrorPage], &names(&1, made))

      provision!(made)

      assert Enum.map([Stylesheet, Component, Layout, Page, ErrorPage], &names(&1, made)) ==
               before
    end

    test "gets its sign-in pages even with no master site to keep the logo in", %{
      site: master,
      made: made
    } do
      Ecto.Adapters.SQL.query!(
        MishkaCmsCore.Repo,
        "UPDATE sites SET master = false WHERE id = $1",
        [Ecto.UUID.dump!(master.id)]
      )

      assert {:error, :no_master_site} = StarterContent.seed(made.id)

      ExUnit.CaptureLog.capture_log(fn -> provision!(made) end)

      assert Enum.count(rows(Page, made), &(&1.section == "auth")) == 8
      assert names(Layout, made) == ["auth"]
    end

    test "seed/2 answers a site that is not there" do
      assert StarterContent.seed(Ash.UUID.generate()) == {:error, :site_not_found}
    end
  end

  # THE NAME THE USER TYPED, not the one the database kept: `Site :create` slugifies `:name`, so a
  # site installed as "Acme Docs" is stored as `acme-docs` — a tenant key, not a masthead.
  test "the brand a caller names is what the header prints", %{site: site} do
    StarterContent.seed!(site, brand: "Acme Docs")

    header = component(site, "site-header")

    assert Enum.find(header.attrs, &(&1.name == "brand")).opts["default"] == "Acme Docs"
    assert header.template =~ "{@brand}"

    for component <- rows(Component, site), template <- [component.template] do
      refute template =~ site.name
    end
  end

  # THE DEV SEEDS' WAY, and the reason a dev site's `/` is production's: the pages come AFTER the
  # installer's home, so nothing a caller brings can stand in its place.
  test "extra pages a caller hands it are written after the installer's home, not instead", %{
    site: site
  } do
    plain = create_site!(name: "plain#{System.unique_integer([:positive])}", active: true)
    StarterContent.seed!(plain)

    report =
      StarterContent.seed!(site,
        extra_pages: [
          %{
            name: "About",
            title: "About",
            path: "/:lang/about",
            description: "Us.",
            template: ~S|<p id="about">Us</p>|
          }
        ]
      )

    assert report.pages == ["/:lang", "/:lang/about"]

    pages = rows(Page, site)
    assert Enum.find(pages, &(&1.path == "/:lang")).template == page(plain, "/:lang").template
    assert Enum.find(pages, &(&1.path == "/:lang/about")).template == ~S|<p id="about">Us</p>|

    for page <- pages do
      assert page.section == "starter"
      assert PageProvision.provisioned_by(page) == "mishka_cms_core"
      assert PageProvision.serves_all_languages?(page)
    end
  end

  test "the error page takes the root layout a caller hands it", %{site: site} do
    StarterContent.seed!(site, root_layout_template: "<html><body>mine</body></html>")

    assert one(ErrorPage, site).root_layout_template == "<html><body>mine</body></html>"
  end

  describe "a group that is not worth a button" do
    test "with no link draws nothing, and the rest of the nav is as given", %{site: site} do
      StarterContent.seed!(site, nav: [{"Home", "/home"}, %{label: "Dev", children: []}])
      template = one(Layout, site).template

      refute template =~ "site-nav-"
      assert template =~ ~s|navigate={site_path("/:lang/home", lang(assigns))}|
    end

    test "labelled in a script with no letter or digit in it is named by its place", %{site: site} do
      StarterContent.seed!(site,
        nav: [
          %{label: "أدوات", children: [{"A", "/a"}]},
          %{label: "Docs & guides", children: [{"B", "/b"}]}
        ]
      )

      template = one(Layout, site).template

      assert template =~ ~s(id="site-nav-group-0-button")
      assert template =~ ~s(id="site-nav-docs-guides-menu")
    end
  end

  # A SITE MADE BEFORE A RELEASE CHANGED THE SIGN-IN CONTENT takes the current one on demand: the
  # rows the starter gave it are written over in place, and nothing an admin wrote is touched.
  describe "rewriting a site's sign-in content" do
    defp stale!(row, changes) do
      row
      |> Ash.Changeset.for_update(:update, changes,
        tenant: row.site_id,
        authorize?: false,
        context: %{page_code: :package}
      )
      |> Ash.update!()
    end

    defp auth_layout(site),
      do: site |> then(&rows(Layout, &1)) |> Enum.find(&(&1.path == "/layouts/auth"))

    test "writes the current templates over the starter's rows, in place", %{site: site} do
      StarterContent.seed!(site)
      StarterContent.ensure_auth!(site)

      reset = page(site, "/:lang/auth/password-reset/:token")
      layout = auth_layout(site)
      header = component(site, "site-header")
      current = {reset.template, layout.template, header.template}

      stale!(reset, %{template: "<p>an older sign-in page</p>", events: [], helpers: []})
      stale!(layout, %{template: "<main>{@inner_content}</main>", helpers: []})
      stale!(header, %{template: "<header>an older header</header>"})

      report = StarterContent.ensure_auth!(site, rewrite: true)

      assert "/:lang/auth/password-reset/:token" in report.rewritten
      assert layout.name in report.rewritten
      assert "site-header" in report.rewritten
      assert report.pages == []

      rewritten = page(site, "/:lang/auth/password-reset/:token")
      assert rewritten.id == reset.id
      assert PageProvision.ours?(rewritten, :mishka_cms_core)
      assert rewritten.extra["auth_role"] == "password_reset"
      assert Enum.any?(rewritten.events, &(&1[:name] == "set_password"))

      assert {rewritten.template, auth_layout(site).template,
              component(site, "site-header").template} == current

      assert component(site, "site-header").attrs == header.attrs
    end

    test "takes a mark the current page no longer has off the row, and keeps an admin's own", %{
      site: site
    } do
      StarterContent.ensure_auth!(site)
      confirm = page(site, "/:lang/auth/confirm-new-user/:token")
      refute Map.has_key?(confirm.extra, "visitors_only")

      stale!(confirm, %{
        extra: Map.merge(confirm.extra, %{"visitors_only" => true, "campaign" => "spring"})
      })

      StarterContent.ensure_auth!(site, rewrite: true)

      assert %{"auth_role" => "confirm_new_user", "campaign" => "spring"} =
               extra = page(site, "/:lang/auth/confirm-new-user/:token").extra

      refute Map.has_key?(extra, "visitors_only")
    end

    test "leaves a sign-in page an admin wrote, and writes over nothing without the option", %{
      site: site
    } do
      StarterContent.ensure_auth!(site)

      starter = page(site, "/:lang/auth/register")

      starter
      |> Ash.Changeset.for_destroy(:destroy, %{}, tenant: site.id, authorize?: false)
      |> Ash.destroy!()

      admins =
        create_page!(site_id: site.id, name: "Our own register", path: "/:lang/auth/register")

      magic = page(site, "/:lang/auth/magic-link")

      stale!(magic, %{
        template: "<p>an older magic link page</p>",
        events: [],
        infos: [],
        helpers: []
      })

      assert StarterContent.ensure_auth!(site).rewritten == []
      assert page(site, "/:lang/auth/magic-link").template == "<p>an older magic link page</p>"

      report = StarterContent.ensure_auth!(site, rewrite: true)

      refute "/:lang/auth/register" in report.rewritten
      assert "/:lang/auth/magic-link" in report.rewritten
      assert page(site, "/:lang/auth/register").template == admins.template
      refute page(site, "/:lang/auth/magic-link").template =~ "an older"
    end
  end

  describe "mix mishka.auth_pages.rewrite" do
    setup do
      Mix.shell(Mix.Shell.Process)
      on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    end

    test "rewrites the sign-in content of the site with that host", %{site: site} do
      StarterContent.ensure_auth!(site)
      sign_in = page(site, "/:lang/auth")

      sign_in
      |> Ash.Changeset.for_update(:update, %{template: "<p>older</p>", events: [], helpers: []},
        tenant: site.id,
        authorize?: false,
        context: %{page_code: :package}
      )
      |> Ash.update!()

      Mix.Tasks.Mishka.AuthPages.Rewrite.run(["--site", site.host])

      assert_received {:mix_shell, :info, [said]}
      assert said =~ "/:lang/auth"
      assert page(site, "/:lang/auth").template == sign_in.template
    end

    test "finds a site by the Unicode spelling of its host, in any case" do
      unicode = "bücher-rewrite-#{System.unique_integer([:positive])}.test"
      site = create_site!(host: unicode)
      StarterContent.ensure_auth!(site)

      for written <- [unicode, String.upcase(unicode), site.host] do
        Mix.Tasks.Mishka.AuthPages.Rewrite.run(["--site", written])
        assert_received {:mix_shell, :info, [said]}
        assert said =~ "/:lang/auth", written
      end

      assert_raise Mix.Error, ~r/xn--zz\.test.*Punycode/, fn ->
        Mix.Tasks.Mishka.AuthPages.Rewrite.run(["--site", "xn--zz.test"])
      end
    end

    test "names no site it cannot find" do
      assert_raise Mix.Error, ~r/No site has the host/, fn ->
        Mix.Tasks.Mishka.AuthPages.Rewrite.run(["--site", "nowhere.test"])
      end

      assert_raise Mix.Error, ~r/Name the site/, fn ->
        Mix.Tasks.Mishka.AuthPages.Rewrite.run([])
      end
    end
  end

  test "takes a site id as well as a record", %{site: site} do
    assert StarterContent.seed!(site.id).pages != []
  end

  test "raises for a site that is not there" do
    assert_raise ArgumentError, fn -> StarterContent.seed!(Ash.UUID.generate()) end
  end

  # THE SIGN-IN PAGES OF A SEEDED SITE, written by `ensure_auth!/1` beside the starter.
  test "the sign-in pages link to each other in the language they answer in", %{site: site} do
    {:ok, _} = Settings.put("site.languages", ["en", "ar"], site_id: site.id)
    forget_settings(~w(site.languages), [site.id])
    StarterContent.seed!(site)
    StarterContent.ensure_auth!(site)
    sign_in = Enum.find(rows(Page, site), &(&1.path == "/:lang/auth/register"))

    assert sign_in.template =~
             ~s|navigate={returning(assigns, site_path("/:lang/auth", @page.language))}|

    assert Enum.any?(sign_in.helpers, &(&1.name == "returning"))
    refute Enum.any?(sign_in.helpers, &(&1.name == "flow_path"))
  end

  defp rows(resource, site) do
    resource
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(site_id == ^site.id)
    |> Ash.read!(authorize?: false, page: [limit: 50])
    |> Map.fetch!(:results)
  end

  defp one(resource, site), do: resource |> rows(site) |> hd()

  defp names(resource, site), do: resource |> rows(site) |> Enum.map(& &1.name) |> Enum.sort()

  defp page(site, path), do: site |> then(&rows(Page, &1)) |> Enum.find(&(&1.path == path))

  defp component(site, name),
    do: site |> then(&rows(Component, &1)) |> Enum.find(&(&1.name == name))
end
