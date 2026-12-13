# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.LanguagesTest do
  @moduledoc """
  A site's languages, and the one capture name the runtime checks against them.

  The list is what stands between `/:lang/about` and a page that answers `/xyz/about` as though
  somebody had written it in `xyz`, so a list that cannot be read has to come out as the one language
  every page starts in, never as an empty list or a crash.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @moduletag :integration

  setup do
    site = create_site!()
    forget_settings(~w(site.languages site.language_urls), [site.id])
    %{site: site}
  end

  # A MASTER BOUNDS EVERY SITE'S LIST. Both settings are global and master-only; the tests set them
  # globally, which is safe only because this module is not async, and forget them on the way out.
  describe "a master's allowed and required languages" do
    setup %{site: site} do
      forget_settings(~w(site.allowed_languages site.required_languages site.languages), [nil])
      {:ok, _} = Settings.put("site.languages", ["en", "he", "fr"], site_id: site.id)
      :ok
    end

    defp allow!(languages), do: {:ok, _} = Settings.put("site.allowed_languages", languages)
    defp require!(languages), do: {:ok, _} = Settings.put("site.required_languages", languages)

    test "with neither set, a site publishes exactly what it lists", %{site: site} do
      assert Languages.allowed() == []
      assert Languages.required() == []
      assert Languages.site(site.id) == ["en", "he", "fr"]
    end

    test "a language the master does not allow is not published", %{site: site} do
      allow!(["en", "he"])

      assert Languages.site(site.id) == ["en", "he"]
    end

    test "a required language is published whether the site listed it or not", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en"], site_id: site.id)
      require!(["he"])

      assert Languages.site(site.id) == ["en", "he"]
    end

    # The first language is the site's default, so the site's own order is kept.
    test "keeps the site's order, the required ones after its own", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)
      require!(["de", "en"])

      assert Languages.site(site.id) == ["he", "en", "de"]
    end

    test "a list the bounds empty falls to the required ones, else the first allowed", %{
      site: site
    } do
      {:ok, _} = Settings.put("site.languages", ["fr"], site_id: site.id)
      allow!(["en", "he"])
      assert Languages.site(site.id) == ["en"]

      require!(["he"])
      assert Languages.site(site.id) == ["he"]
    end

    test "the global list is bounded the same way" do
      {:ok, _} = Settings.put("site.languages", ["en", "fr"])
      allow!(["en", "he"])
      require!(["he"])

      assert Languages.site(nil) == ["en", "he"]
    end

    test "the bounds are read from the global rows alone, never a site's", %{site: site} do
      {:ok, _} = Settings.put("site.allowed_languages", ["en"], site_id: site.id)
      forget_settings(~w(site.allowed_languages), [site.id])

      assert Languages.allowed() == []
      assert Languages.site(site.id) == ["en", "he", "fr"]
    end

    test "a site cannot save a language the master does not allow" do
      allow!(["en", "he"])

      assert Languages.valid?(["en", "he"])
      assert Languages.valid?(["HE"])
      refute Languages.valid?(["en", "fr"])
    end

    test "with nothing allowed, any language code can be saved" do
      assert Languages.valid?(["en", "fr", "pt-br"])
    end
  end

  describe "primary/1 — the language a request that names none is answered in" do
    test "is the first of the site's list", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en", "ar"], site_id: site.id)

      assert Languages.primary(site.id) == "he"
    end

    # There is no second setting to disagree with the list — reordering it IS how the default moves.
    test "follows the list when it is reordered", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
      assert Languages.primary(site.id) == "en"

      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)
      assert Languages.primary(site.id) == "he"
    end

    test "is English for a site that has no list, and for no site at all", %{site: site} do
      assert Languages.primary(site.id) == "en"
      assert Languages.primary(nil) == "en"
    end

    # Every builder editor session asks it when it opens, so it reads the settings cache alone.
    test "reads the cached settings with no query", %{site: site} do
      forget_settings(~w(site.allowed_languages site.required_languages), [nil])
      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)
      {:ok, _} = Settings.put("site.allowed_languages", ["en", "he", "fr"])
      {:ok, _} = Settings.put("site.required_languages", ["en"])

      handler = "languages-primary-#{System.unique_integer([:positive])}"
      parent = self()

      :ok =
        :telemetry.attach(
          handler,
          [:mishka_cms_core, :repo, :query],
          fn _event, _measure, _meta, _config -> send(parent, {:query, handler}) end,
          nil
        )

      primaries = for _open <- 1..5, do: Languages.primary(site.id)
      :telemetry.detach(handler)

      assert primaries == List.duplicate("he", 5)
      refute_received {:query, ^handler}
    end
  end

  describe "remembered/2 — a session outlives the setting that justified it" do
    test "keeps a language the site still publishes in", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)

      assert Languages.remembered("he", site.id) == "he"
    end

    # The reason this function exists: a site that drops `he` would otherwise keep sending everyone
    # who ever chose it to Hebrew addresses that now answer nothing.
    test "forgets one it has dropped", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
      assert Languages.remembered("he", site.id) == "he"

      {:ok, _} = Settings.put("site.languages", ["en"], site_id: site.id)
      assert Languages.remembered("he", site.id) == nil
    end

    test "is nil for anything that is not a language it holds", %{site: site} do
      assert Languages.remembered(nil, site.id) == nil
      assert Languages.remembered("", site.id) == nil
      assert Languages.remembered(:he, site.id) == nil
      assert Languages.remembered(7, site.id) == nil
    end
  end

  describe "leading/2 — the language a path names" do
    test "is the first segment when the site publishes in it" do
      assert Languages.leading(["ar", "pricing"], ["en", "ar"]) == "ar"
      assert Languages.leading(["en"], ["en", "ar"]) == "en"
    end

    test "is nil for a first segment that is not one of them" do
      assert Languages.leading(["pricing"], ["en", "ar"]) == nil
      assert Languages.leading(["de", "about"], ["en", "ar"]) == nil
      assert Languages.leading(["favicon.ico"], ["en", "ar"]) == nil
    end
  end

  describe "name/1 — a code in a sentence a person reads" do
    test "is the language's name, whatever the code's case or spacing" do
      assert Languages.name("he") == "Hebrew"
      assert Languages.name(" EN ") == "English"
      assert Languages.name(:fr) == "French"
    end

    test "names a regional language as CLDR does" do
      assert Languages.name("pt-br") == "Brazilian Portuguese"
      assert Languages.name("en-GB") == "British English"
      assert Languages.name("he-il") == "Hebrew (Israel)"
    end

    test "is the code itself for a language it has no name for, and nothing for no code" do
      assert Languages.name("xx") == "XX"
      assert Languages.name("") == nil
      assert Languages.name(nil) == nil
    end
  end

  describe "names/1 — several codes as one phrase" do
    test "names each language once, in alphabetical order, joined as English joins a list" do
      assert Languages.names(["he"]) == "Hebrew"
      assert Languages.names(["he", "fr"]) == "French and Hebrew"
      assert Languages.names(["he", "de", "fr", "he"]) == "French, German, and Hebrew"
    end

    test "is empty for no languages" do
      assert Languages.names([]) == ""
      assert Languages.names([nil]) == ""
    end
  end

  # The names, their order and the joining words are CLDR's for the reader's language — Hebrew
  # here, whose data a test downloads the first time it reads it — not Gettext messages.
  describe "names in the reader's language" do
    setup do
      MishkaCmsCore.Runtime.Languages.speak("ar")
      :ok
    end

    test "a language's name is the reader's language's" do
      assert Languages.name("ar") == "العربية"
      assert Languages.name("pt-br") == "البرتغالية البرازيلية"
      assert Languages.name("xx") == "XX"
    end

    test "several are put in the reader's alphabetical order and joined as it joins a list" do
      assert Languages.names(["fr", "ar"]) == "العربية والفرنسية"
      assert Languages.names(["fr", "pt", "de"]) == "الألمانية والبرتغالية والفرنسية"
    end

    test "the same languages are put in the English order when the reader's language is English" do
      MishkaCmsCore.Runtime.Languages.speak("en")

      assert Languages.names(["pt", "fr"]) == "French and Portuguese"
      assert Languages.names(["fr", "pt", "de"]) == "French, German, and Portuguese"
    end
  end

  describe "session/0" do
    test "names the key a visitor's language is remembered under" do
      assert Languages.session() == "site_language"
      assert Languages.session() != Languages.capture()
    end
  end

  describe "admin/1 — the language an admin reads the dashboard in" do
    test "is the one the session keeps" do
      assert Languages.admin(%{Languages.admin_session() => "he"}) == "he"
    end

    test "is English when the session keeps none" do
      assert Languages.admin(%{}) == "en"
      assert Languages.admin(%{Languages.admin_session() => nil}) == "en"
    end

    test "is kept apart from the language a visitor reads the site in" do
      assert Languages.admin_session() != Languages.session()
      assert Languages.admin(%{Languages.session() => "he"}) == "en"
    end
  end

  describe "admin_choices/1" do
    test "offers the site's languages, in its order, and English", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "de"], site_id: site.id)

      assert Languages.admin_choices(site.id) == ["he", "de", "en"]
    end

    test "offers English once when the site lists it", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)

      assert Languages.admin_choices(site.id) == ["he", "en"]
    end
  end

  describe "site/1" do
    test "reads the site's own list", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he", "ar"], site_id: site.id)

      assert Languages.site(site.id) == ["en", "he", "ar"]
    end

    test "reads each code as its canonical tag and drops what is not a language", %{site: site} do
      {:ok, _} =
        Settings.put("site.languages", [" AR ", "en", "english", "pt-br", "xx", 7],
          site_id: site.id
        )

      assert Languages.site(site.id) == ["ar", "en", "pt-BR"]
    end

    test "is English alone when nothing usable is set", %{site: site} do
      {:ok, _} = Settings.put("site.languages", "en, he", site_id: site.id)
      assert Languages.site(site.id) == ["en"]

      {:ok, _} = Settings.put("site.languages", [], site_id: site.id)
      assert Languages.site(site.id) == ["en"]
    end
  end

  describe "public_slug/1" do
    test "slugs the slug field in place, with the site's locales" do
      assert Languages.public_slug() ==
               [
                 from: :slug,
                 into: :slug,
                 locales: {Languages, :slug_locales, []},
                 script_resolver: {Languages, :scripts, []}
               ]
    end

    test "overrides replace or add options" do
      options = Languages.public_slug(language: :language)

      assert options[:language] == :language
      assert options[:from] == :slug
      assert options[:locales] == {Languages, :slug_locales, []}
    end
  end

  # THROUGH `MishkaSlug.Change`, the way a resource with a public slug (a blog post, a document)
  # gives it: `locales: {Languages, :slug_locales, []}`, read against the changeset being saved.
  describe "slug_locales/1 — the scripts a public slug keeps" do
    setup do
      forget_settings(~w(site.languages site.allowed_languages site.required_languages), [nil])
      :ok
    end

    defp public_slug(title, changeset) do
      {:ok, opts} = MishkaSlug.Change.init(Languages.public_slug(from: :title, into: :title))

      MishkaSlug.slugify(title, MishkaSlug.Change.slug_options(opts, changeset))
    end

    defp for_site(site_id),
      do: MishkaCmsCore.Runtime.Page |> Ash.Changeset.new() |> Ash.Changeset.set_tenant(site_id)

    test "a site publishing in Arabic and English keeps both scripts and drops others", %{
      site: site
    } do
      {:ok, _} = Settings.put("site.languages", ["ar", "en"], site_id: site.id)

      assert Languages.slug_locales(for_site(site.id)) == ["ar", "en"]

      assert public_slug("دروس React في ١٠ دقائق", for_site(site.id)) ==
               {:ok, "دروس-react-في-١٠-دقائق"}

      assert public_slug("Привет React", for_site(site.id)) == {:ok, "react"}
    end

    test "the record's own site_id is read when the write names no tenant", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["ar"], site_id: site.id)

      changeset =
        MishkaCmsCore.Runtime.Page
        |> Ash.Changeset.new()
        |> Ash.Changeset.force_change_attribute(:site_id, site.id)

      assert public_slug("قائمة‌الأسعار", changeset) == {:ok, "قائمةالأسعار"}
    end

    test "a site with no languages set keeps Latin letters only", %{site: site} do
      assert Languages.slug_locales(for_site(site.id)) == ["en"]
      assert public_slug("Café دروس", for_site(site.id)) == {:ok, "cafe"}
      assert public_slug("قائمة‌الأسعار", for_site(site.id)) == {:error, :no_allowed_script}
    end
  end

  describe "scripts/1" do
    test "gives the script CLDR writes a language in" do
      assert Languages.scripts("en") == {:ok, [:latin]}
      assert {:ok, [:arabic]} = Languages.scripts("ar")
      assert {:ok, [:cyrillic]} = Languages.scripts("tt")
      assert {:ok, [:latin]} = Languages.scripts("sr-Latn")
      assert {:ok, [:arabic]} = Languages.scripts("pa-Arab")
    end

    test "a code CLDR does not know is :error, never a crash" do
      assert Languages.scripts("not a code") == :error
      assert Languages.scripts("") == :error
      assert Languages.scripts(nil) == :error
    end
  end

  describe "public slugs follow the site's scripts" do
    setup do
      n = System.unique_integer([:positive])
      %{site: create_site!(name: "scripts-#{n}", host: "scripts-#{n}.test")}
    end

    defp slug_for(site, languages, title) do
      forget_settings(~w(site.languages), [site.id])
      {:ok, _} = Settings.put("site.languages", languages, site_id: site.id)
      {:ok, opts} = MishkaSlug.Change.init(Languages.public_slug(from: :title, into: :title))

      changeset =
        MishkaCmsCore.Runtime.Page |> Ash.Changeset.new() |> Ash.Changeset.set_tenant(site.id)

      MishkaSlug.slugify(title, MishkaSlug.Change.slug_options(opts, changeset))
    end

    test "tt allows Cyrillic, sr-Latn does not", %{site: site} do
      assert {:ok, "сәлам"} = slug_for(site, ["tt"], "Сәлам")
      assert {:error, :no_allowed_script} = slug_for(site, ["sr-Latn"], "Сәлам")
      assert {:ok, "salam"} = slug_for(site, ["sr-Latn"], "Salam")
    end

    test "pa-Arab allows Arabic letters", %{site: site} do
      assert {:ok, _} = slug_for(site, ["pa-Arab"], "سعر")
    end
  end

  describe "site_named/1" do
    test "reads the list of the site the routing table names" do
      n = System.unique_integer([:positive])
      site = create_site!(name: "languages-#{n}", host: "languages-#{n}.test")
      forget_settings(~w(site.languages), [site.id])
      {:ok, _} = Settings.put("site.languages", ["he"], site_id: site.id)

      :ok =
        SiteState.save(%{
          id: site.id,
          name: site.name,
          host: site.host,
          priority: site.priority,
          active: site.active,
          master: site.master
        })

      on_exit(fn -> SiteState.delete(site.id) end)

      assert Languages.site_named(site.name) == ["he"]
    end

    test "is English alone for a site it does not know" do
      assert Languages.site_named("no-such-site-#{System.unique_integer([:positive])}") == ["en"]
    end
  end

  test "captures?/1 finds a lang capture in any segment, as :lang or *lang" do
    assert Languages.captures?("/:lang")
    assert Languages.captures?("/docs/:lang/:section")
    assert Languages.captures?("/shop/:category/:lang")
    assert Languages.captures?("/files/*lang")
    refute Languages.captures?("/he/about")
    refute Languages.captures?("/:language/about")
    refute Languages.captures?(nil)
  end

  # ONE FUNCTION BUILDS EVERY PUBLIC ADDRESS, so each mode is pinned here once: a link in a
  # template, a page's editions, the sitemap, robots.txt and a redirect all read it.
  describe "url/3 — a stored path's public address" do
    setup %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
      :ok
    end

    defp mode!(site, mode),
      do: {:ok, _} = Settings.put("site.language_urls", mode, site_id: site.id)

    test "leaves the primary language unprefixed by default", %{site: site} do
      assert Languages.url_mode(site.id) == "prefix_others"

      assert Languages.url("/:lang/blog", %{"lang" => "en"}, site.id) == "/blog"
      assert Languages.url("/:lang/blog", %{"lang" => "he"}, site.id) == "/he/blog"
      assert Languages.url("/:lang", %{"lang" => "en"}, site.id) == "/"
      assert Languages.url("/:lang", %{"lang" => "he"}, site.id) == "/he"
    end

    test "drops a literal first segment that is the primary language, and only that one", %{
      site: site
    } do
      assert Languages.url("/en/pricing", %{}, site.id) == "/pricing"
      assert Languages.url("/en", %{}, site.id) == "/"
      assert Languages.url("/he/pricing", %{}, site.id) == "/he/pricing"
      assert Languages.url("/pricing", %{}, site.id) == "/pricing"
      assert Languages.url("/", %{}, site.id) == "/"

      # A lang anywhere but the first segment is an ordinary capture.
      assert Languages.url("/docs/:lang/intro", %{"lang" => "en"}, site.id) == "/docs/en/intro"
      assert Languages.url("/docs/en", %{}, site.id) == "/docs/en"
    end

    test "prefixes every language in prefix_all", %{site: site} do
      mode!(site, "prefix_all")

      assert Languages.url_mode(site.id) == "prefix_all"
      assert Languages.url("/:lang/blog", %{"lang" => "en"}, site.id) == "/en/blog"
      assert Languages.url("/:lang", %{"lang" => "en"}, site.id) == "/en"
      assert Languages.url("/en/pricing", %{}, site.id) == "/en/pricing"
    end

    test "follows the site's first language", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)

      assert Languages.url("/:lang/blog", %{"lang" => "he"}, site.id) == "/blog"
      assert Languages.url("/:lang/blog", %{"lang" => "en"}, site.id) == "/en/blog"
    end

    test "is nil for a language the site does not publish, or a capture it is not given", %{
      site: site
    } do
      refute Languages.url("/:lang/blog", %{"lang" => "de"}, site.id)
      refute Languages.url("/:lang/blog", %{}, site.id)
      refute Languages.url("/:lang/blog/:slug", %{"lang" => "he"}, site.id)

      # A literal path names no capture to hold to the list.
      assert Languages.url("/de/about", %{}, site.id) == "/de/about"
    end

    test "fills every capture, percent-encoding each and each segment of a rest", %{site: site} do
      captures = %{"lang" => "he", "slug" => "hello world", "rest" => "a b/c"}

      assert Languages.url("/:lang/blog/:slug", captures, site.id) == "/he/blog/hello%20world"
      assert Languages.url("/:lang/docs/*rest", captures, site.id) == "/he/docs/a%20b/c"

      assert Languages.url("/:lang/blog/:slug", %{captures | "lang" => "en"}, site.id) ==
               "/blog/hello%20world"
    end

    test "fills a capture in any segment, a rest across several, and keeps every literal", %{
      site: site
    } do
      mode!(site, "prefix_all")

      assert Languages.url(
               "/docs/:lang/:section",
               %{"lang" => "he", "section" => "setup"},
               site.id
             ) ==
               "/docs/he/setup"

      assert Languages.url(
               "/shop/:category/:lang",
               %{"category" => "books", "lang" => "en"},
               site.id
             ) ==
               "/shop/books/en"

      assert Languages.url("/files/*rest", %{"rest" => "a/b c"}, site.id) == "/files/a/b%20c"
      assert Languages.url("/about", %{}, site.id) == "/about"
      assert Languages.url("/", %{}, site.id) == "/"
      refute Languages.url("/files/*rest", %{"rest" => ""}, site.id)
    end

    test "url/4 builds in the mode it is given, whatever the site's", %{site: site} do
      mode!(site, "prefix_all")

      assert Languages.url("/:lang/blog", %{"lang" => "en"}, site.id, "prefix_others") == "/blog"
      assert Languages.url("/en/blog", %{}, site.id, "prefix_others") == "/blog"
    end

    test "a value that is no mode reads prefix_others", %{site: site} do
      mode!(site, "sideways")

      assert Languages.url_mode(site.id) == "prefix_others"
      assert Languages.url_modes() == ["prefix_others", "prefix_all"]
    end
  end

  describe "implied/2 — the language of an address that names none" do
    setup %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
      :ok
    end

    test "is the primary language while the site leaves it unprefixed", %{site: site} do
      assert Languages.implied(["blog"], site.id) == "en"
      assert Languages.implied([], site.id) == "en"
      assert Languages.implied(["de", "about"], site.id) == "en"
    end

    test "is nil for an address that names one of the site's languages", %{site: site} do
      refute Languages.implied(["he", "blog"], site.id)
      refute Languages.implied(["en", "blog"], site.id)
    end

    test "is nil when every language is prefixed", %{site: site} do
      {:ok, _} = Settings.put("site.language_urls", "prefix_all", site_id: site.id)

      refute Languages.implied(["blog"], site.id)
    end
  end

  describe "in_site_order/3" do
    test "is the site's order, the primary first, other languages after by code", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en", "de"], site_id: site.id)
      items = for language <- ["de", "zz", "en", "ar", "he"], do: %{language: language}

      assert Enum.map(Languages.in_site_order(items, site.id), & &1.language) ==
               ["he", "en", "de", "ar", "zz"]
    end

    test "reads the code with the function given", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["he", "en"], site_id: site.id)

      assert Languages.in_site_order(["en", "he"], site.id, & &1) == ["he", "en"]
    end
  end

  describe "switcher/2" do
    test "names each language in itself, with its lang and dir, the current one marked" do
      editions = [
        %{language: "en", path: "/about", title: "About"},
        %{language: "ar", path: "/ar/about"},
        %{language: "pt-BR", path: "/pt-BR/about", name: "Português"}
      ]

      assert [en, ar, pt] = Languages.switcher(editions, "ar")

      assert %{name: "English", lang: "en", dir: "ltr", current?: false, title: "About"} = en
      assert %{name: "العربية", lang: "ar", dir: "rtl", current?: true, path: "/ar/about"} = ar
      assert %{name: "Português", lang: "pt-BR", current?: false} = pt
    end

    test "keeps the editions' order and leaves out a code that names no language" do
      editions = [
        %{language: "fr", path: "/fr"},
        %{language: "xx", path: "/xx"},
        %{language: "en", path: "/"}
      ]

      assert Enum.map(Languages.switcher(editions, "en"), & &1.lang) == ["fr", "en"]
    end

    test "marks none current for a page language that is not one" do
      editions = [%{language: "en", path: "/"}, %{language: "fr", path: "/fr"}]
      :ok = Languages.speak("de")

      refute Enum.any?(Languages.switcher(editions, "xx"), & &1.current?)
    end
  end
end
