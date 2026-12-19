# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.ShareCardTest.ThingSeo do
  @moduledoc false
  def call(%{record: "test:thing"} = seo),
    do: {:reply, :halt, %{seo | var_docs: [%{key: "thing.title"}]}}

  def call(seo), do: {:reply, seo}
end

defmodule MishkaCmsCore.Runtime.ShareCardTest.OwnCardSeo do
  @moduledoc false
  def call(%{title: "Own card"} = seo),
    do: {:reply, %{seo | image: "/uploads/#{seo.site_id}/share/landing-own.jpg", card: false}}

  def call(seo), do: {:reply, seo}
end

defmodule MishkaCmsCore.Runtime.ShareCardTest.SweptListener do
  @moduledoc false
  use MishkaInstaller.Event.Hook,
    event: MishkaCmsCore.Runtime.ShareCard.swept_event(),
    initial: %{priority: 50}

  @impl true
  def call(data) do
    send(self(), {:swept, data})
    {:reply, data}
  end
end

defmodule MishkaCmsCore.Runtime.ShareCardTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.ShareCard`: the picture a shared link to a page shows. Asked for, it is
  queued, never drawn in the request; its job draws it in a separate process, where it is then
  served; and a page's head shows it where nothing of the page's own takes its place.

  `:media_static_dir` points the files at the test's own folder; `async: false` — `AssetsState`,
  the settings cache and that folder are process-global. Each test's site has a name of its own and
  leaves `SiteState` when it ends: the site cache is shared too, and a name another test left there
  refuses this test's site.
  """
  use MishkaCmsCore.DataCase, async: false

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  use Oban.Testing, repo: @repo

  alias MishkaCmsCore.Runtime.{PageShareCard, Seo, ShareCard}
  alias MishkaCmsCore.Runtime.ShareCardTest.{OwnCardSeo, SweptListener, ThingSeo}
  alias MishkaCmsCore.Runtime.States.{AssetsState, SettingsState, SiteState, TranslationsState}
  alias MishkaCmsCore.Runtime.Workers.{ShareCardRefreshWorker, ShareCardSweepWorker}
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.{Event, EventHandler}

  @base "https://cards.test"

  setup do
    dir = Path.join(System.tmp_dir!(), "share_card_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)
    snapshot = SettingsState.snapshot()

    name = "cards#{System.unique_integer([:positive])}"
    site = create_site!(name: name, host: "#{name}.test", active: true)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      SettingsState.restore(snapshot)
      SiteState.delete(site.id)
      File.rm_rf(dir)
    end)

    {:ok, _} = Settings.put("site.title", "Acme Studio", site_id: site.id)

    %{site: site, dir: dir}
  end

  describe "image/2" do
    test "queues a card the first time, once, and answers it when it is drawn", %{site: site} do
      card = %{title: "Launch week", description: "Five releases in five days.", site: "Acme"}
      key = ShareCard.key(card)

      assert ShareCard.image(site.id, card) == nil
      assert ShareCard.image(site.id, card) == nil
      assert [job] = all_enqueued(worker: ShareCard)
      assert job.args["key"] == key
      assert job.args["site_id"] == site.id

      assert :ok = perform_job(ShareCard, job.args)

      assert ShareCard.image(site.id, card) == %{
               url: "/uploads/#{site.id}/share/#{key}.jpg",
               width: 1200,
               height: 630,
               type: "image/jpeg"
             }
    end

    test "a card drawn before is found on disk, with nothing queued", %{site: site, dir: dir} do
      card = %{title: "Drawn on another node"}
      key = ShareCard.key(card)
      path = Path.join([dir, "uploads", site.id, "share", key <> ".jpg"])
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "jpeg")

      assert %{url: url} = ShareCard.image(site.id, card)
      assert url == "/uploads/#{site.id}/share/#{key}.jpg"
      assert all_enqueued(worker: ShareCard) == []
    end

    test "a card with no title, or no site, is nothing and queues nothing", %{site: site} do
      assert ShareCard.image(site.id, %{title: "  ", description: "only this"}) == nil
      assert ShareCard.image(nil, %{title: "No site"}) == nil
      assert all_enqueued(worker: ShareCard) == []
    end
  end

  describe "key/1" do
    test "names what the card shows, whichever way its keys and spaces are written" do
      assert ShareCard.key(%{title: "Launch  week", meta: ["Mar 3"]}) ==
               ShareCard.key(%{"title" => " Launch week ", "meta" => ["Mar 3", ""]})

      refute ShareCard.key(%{title: "Launch week"}) == ShareCard.key(%{title: "Launch day"})

      refute ShareCard.key(%{title: "Launch week"}) ==
               ShareCard.key(%{title: "Launch week", logo: "/images/new-logo.png"})
    end
  end

  describe "static_headers/1" do
    test "keeps a card a year in any cache, and adds nothing to another upload" do
      site_id = Ecto.UUID.generate()
      card = ShareCard.url(site_id, ShareCard.key(%{title: "Launch week"}))

      assert Plug.Test.conn(:get, card) |> ShareCard.static_headers() == %{
               "cache-control" => "public, max-age=31536000, immutable"
             }

      for path <- [
            "/uploads/#{site_id}/share",
            "/uploads/#{site_id}/share/nested/card.jpg",
            "/uploads/#{site_id}/forms",
            "/uploads/#{site_id}/forms/nested/file.txt",
            "/uploads/#{site_id}/media",
            "/fonts/fonts.css"
          ] do
        assert Plug.Test.conn(:get, path) |> ShareCard.static_headers() == %{}, path
      end
    end

    # A VISITOR'S FILE IS SERVED FROM THE SITE'S OWN ORIGIN, so it is saved rather than shown.
    test "makes a file a visitor uploaded a download, never sniffed and sandboxed" do
      site_id = Ecto.UUID.generate()

      for name <- ["a1b2.png", "a1b2.html", "a1b2.svg", "a1b2", "A1B2.TXT"] do
        headers =
          "/uploads/#{site_id}/forms/#{name}"
          |> then(&Plug.Test.conn(:get, &1))
          |> ShareCard.static_headers()

        assert headers == %{
                 "content-disposition" => "attachment",
                 "x-content-type-options" => "nosniff",
                 "content-security-policy" => "sandbox"
               },
               name
      end
    end

    test "never lets a media file be sniffed into another type, and sandboxes an SVG among them" do
      site_id = Ecto.UUID.generate()

      for name <- ["cover.png", "clip.mp4", "guide.pdf"] do
        conn = Plug.Test.conn(:get, "/uploads/#{site_id}/media/uncategorized/#{name}")

        assert ShareCard.static_headers(conn) == %{"x-content-type-options" => "nosniff"}, name
      end

      for name <- ["logo.svg", "LOGO.SVG"] do
        conn = Plug.Test.conn(:get, "/uploads/#{site_id}/media/brand/#{name}")

        assert ShareCard.static_headers(conn) == %{
                 "x-content-type-options" => "nosniff",
                 "content-security-policy" => "sandbox"
               },
               name
      end
    end
  end

  describe "the drawing" do
    test "is a 1200×630 JPEG", %{site: site} do
      card = %{
        "title" => "Introducing the share card, a title long enough to take more than one line",
        "description" => "What a link to this page shows where it is shared.",
        "eyebrow" => "Release",
        "site" => "Acme",
        "host" => "cards.test",
        "people" => [%{"name" => "Mona", "image" => nil}, %{"name" => "Shahryar"}],
        "byline" => "Core team",
        "meta" => ["Mar 3, 2025", "5 min read"]
      }

      assert {:ok, image} = drawn(site, card)
      assert {Image.width(image), Image.height(image)} == {1200, 630}
    end

    # Three people with no picture are three initial discs, 60 px tall, 46 px apart, from the left
    # margin at x = 72 to 72 + 66 + 2 * 46, on the bottom margin: the stack keeps its width and height.
    test "the avatar stack keeps its width and height", %{site: site} do
      card = %{
        "title" => "Three people",
        "people" => [%{"name" => "Mona"}, %{"name" => "Bob"}, %{"name" => "Ali"}]
      }

      assert {:ok, image} = drawn(site, card)

      disc? = fn x, y ->
        {:ok, [r, _g, b | _]} = Image.get_pixel(image, x, y)
        r > 90 and b > 200
      end

      for i <- 0..2, do: assert(disc?.(105 + 46 * i, 550), "disc #{i} is not where it was")

      refute disc?.(105, 494), "the stack grew taller"
      refute disc?.(105, 562), "the stack grew taller"
      refute disc?.(72 + 66 + 2 * 46 + 4, 528), "the stack grew wider"
    end

    test "draws right-to-left text", %{site: site} do
      card = %{
        "title" => "تقديم ميشكا تشيليكوم",
        "site" => "ميشكا",
        "people" => [%{"name" => "مونا"}]
      }

      assert {:ok, image} = drawn(site, card)
      assert Image.width(image) == 1200
    end

    # The page's language decides the direction, never the first letter of its title: an Arabic
    # page whose title starts with a Latin brand is drawn from the right, an English page whose
    # title starts with an Arabic name from the left. The three discs sit on the bottom margin, at
    # x = 105 + 46 * i from the left, or mirrored from the right.
    test "an Arabic page is drawn right to left, whatever script its title starts with", %{
      site: site
    } do
      disc? = &disc?/3
      people = [%{"name" => "Mona"}, %{"name" => "Bob"}, %{"name" => "Ali"}]

      assert {:ok, arabic} =
               drawn(site, %{
                 "title" => "Mishka 1.0 is out",
                 "language" => "ar",
                 "people" => people
               })

      for i <- 0..2, do: assert(disc?.(arabic, 1200 - 105 - 46 * i, 550), "disc #{i}")
      refute disc?.(arabic, 105, 550), "an Arabic page drawn from the left"

      assert {:ok, english} =
               drawn(site, %{
                 "title" => "مونا on the new release",
                 "language" => "en",
                 "people" => people
               })

      for i <- 0..2, do: assert(disc?.(english, 105 + 46 * i, 550), "disc #{i}")
      refute disc?.(english, 1200 - 105, 550), "an English page drawn from the right"
    end

    test "joins the names as the page's language writes a list, and says its direction", %{
      site: site
    } do
      people = [%{"name" => "Mona"}, %{"name" => "Bob"}]

      assert %{"direction" => "rtl", "names" => arabic} =
               ShareCard.prepare(%{"language" => "ar", "people" => people}, site.id)

      assert arabic == MishkaCmsCore.Localized.list(["Mona", "Bob"], locale: "ar")
      refute arabic =~ ","

      assert %{"direction" => "ltr", "names" => "Mona and Bob"} =
               ShareCard.prepare(%{"language" => "en", "people" => people}, site.id)

      assert %{"direction" => "ltr"} = ShareCard.prepare(%{"title" => "مونا"}, site.id)
    end

    test "draws the site's own pictures and leaves out what it cannot read", %{
      site: site,
      dir: dir
    } do
      folder = Path.join([dir, "uploads", site.id, "media", "covers"])
      File.mkdir_p!(folder)
      Image.write!(Image.new!(64, 64, color: :purple), Path.join(folder, "cover.png"))
      File.write!(Path.join(folder, "broken.jpg"), "not a picture at all")
      File.write!(Path.join(folder, "logo.svg"), ~s(<svg xmlns="http://www.w3.org/2000/svg"/>))

      for picture <- [
            "/uploads/#{site.id}/media/covers/cover.png",
            "/uploads/#{site.id}/media/covers/broken.jpg",
            "/uploads/#{site.id}/media/../../../etc/passwd",
            "https://elsewhere.test/cover.png"
          ] do
        card = %{
          "title" => "With a picture",
          "picture" => picture,
          "logo" => "/uploads/#{site.id}/media/covers/logo.svg",
          "people" => [%{"name" => "Mona", "image" => picture}]
        }

        assert {:ok, image} = drawn(site, card), "#{picture} was not drawn around"
        assert Image.width(image) == 1200
      end
    end

    # A dark logo with see-through parts would vanish on the card's dark background: it stands on a
    # light ground, read on the far side from the text, where the card darkens it least.
    test "a picture's see-through parts stand on a light ground, so a dark logo still shows", %{
      site: site,
      dir: dir
    } do
      folder = Path.join([dir, "uploads", site.id, "media", "covers"])
      File.mkdir_p!(folder)
      clear = Image.new!(64, 64, color: [0, 0, 0, 0], bands: 4)
      Image.write!(clear, Path.join(folder, "clear.png"))

      card = %{"title" => "A logo", "picture" => "/uploads/#{site.id}/media/covers/clear.png"}
      assert {:ok, image} = drawn(site, card)

      {:ok, [r, g, b | _alpha]} = Image.get_pixel(image, 1150, 315)
      assert r + g + b > 3 * 150, "the far side is #{inspect([r, g, b])}, not light"
    end

    # The peer allows the picture loaders and SVG alone, and SVG is what a logo often is.
    test "draws a site's SVG logo on its tile", %{site: site, dir: dir} do
      folder = Path.join([dir, "uploads", site.id, "media", "brand"])
      File.mkdir_p!(folder)

      File.write!(
        Path.join(folder, "logo.svg"),
        ~s(<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="#ff0000"/></svg>)
      )

      card = %{"title" => "A logo", "logo" => "/uploads/#{site.id}/media/brand/logo.svg"}
      assert {:ok, image} = drawn(site, card)

      assert {:ok, [r, g, b]} = Image.get_pixel(image, 100, 82)
      assert r > 200 and g < 60 and b < 60, "the logo tile is #{inspect([r, g, b])}, not the logo"
    end

    # Image 1.0 names a one-band picture `:bw`; a card's see-through layers are a colour joined to
    # one such band, and must still come out sRGB with an alpha band to be laid over the card.
    test "a one-band mask joined to a colour is still an sRGB layer with alpha" do
      mask = Image.new!(8, 8, color: [0], bands: 1)
      layer = Vix.Vips.Operation.bandjoin!([Image.new!(8, 8, color: [124, 77, 255]), mask])

      assert Image.colorspace(mask) == :bw
      assert {Image.colorspace(layer), Vix.Vips.Image.bands(layer)} == {:srgb, 4}
      assert Image.has_alpha?(layer)
    end
  end

  describe "the description" do
    @category "Release notes and news for Mishka's open-source projects: Mishka CMS, Mishka Chelekom, the Phoenix UI library, and GuardedStruct, a validation library for Elixir structs."

    @long Enum.join(
            [
              "Mishka CMS is an open-source multi-site CMS built on Phoenix LiveView.",
              "It keeps every page, setting and translation in one place.",
              "It ships a visual editor, a blog, a documentation engine and a plugin system.",
              "Each site has its own domain, theme, language and permissions.",
              "Editors work in the browser with live previews while developers extend everything through typed events.",
              "Releases are versioned, drafts are kept, and every change can be rolled back from the history.",
              "Nothing is hidden behind a paywall: the core, the blog and the documentation extension are free."
            ],
            " "
          )

    test "is shown whole, however long the page's own text is, in as many lines as fit" do
      for description <- [
            @category,
            "Lifetime access to Mishka CMS, the open-source multi-site CMS on Phoenix LiveView, is $250 until the offer ends.",
            "A short one."
          ] do
        card = %{
          "title" => "Mishka Projects",
          "description" => description,
          "eyebrow" => "Category"
        }

        assert {:ok, %{title_size: 60, description_size: size, description: ^description}} =
                 ShareCard.layout(card)

        assert size in 21..27
      end
    end

    test "is set smaller, then the title steps down, before any of it is cut" do
      title = "Introducing the share card, a title long enough to take more than one line on it"
      card = %{"title" => title, "description" => @category, "eyebrow" => "Release"}

      assert {:ok, %{title_size: title_size, description_size: size, description: @category}} =
               ShareCard.layout(card)

      assert title_size in [44, 52, 60]
      assert size in 21..27
    end

    test "is shown whole beside a picture, where the text is narrower" do
      card = %{
        "title" => "With a picture",
        "description" => @category,
        "picture" => "/uploads/site/media/cover.png"
      }

      assert {:ok, %{description: @category}} = ShareCard.layout(card)
    end

    test "is shown whole in Arabic, drawn from the right" do
      description =
        "هذه المكتبة مجموعة من مكونات واجهة المستخدم لفينيكس ولايف فيو تُنسخ إلى مشروعك بأمر واحد، مع الوضع الداكن وألوان مخصصة."

      card = %{"title" => "تقديم ميشكا تشيليكوم", "description" => description}
      assert {:ok, %{description: ^description}} = ShareCard.layout(card)
    end

    test "is cut at the end of a sentence, else at a word, when no size shows it whole" do
      title = "Introducing the share card, a title long enough to take more than one line on it"

      card = %{
        "title" => title,
        "description" => @long,
        "eyebrow" => "Docs",
        "picture" => "/uploads/site/media/cover.png"
      }

      assert {:ok, %{title_size: 44, description_size: 21, description: shown}} =
               ShareCard.layout(card)

      assert shown != @long
      assert String.starts_with?(@long, shown)
      assert String.ends_with?(shown, ".")

      one_sentence = String.replace(@long, ". ", ", ")

      assert {:ok, %{description: words}} =
               ShareCard.layout(%{card | "description" => one_sentence})

      assert String.ends_with?(words, "…")
      cut = String.trim_trailing(words, "…")
      assert String.starts_with?(one_sentence, cut)
      assert String.replace_prefix(one_sentence, cut, "") =~ ~r/^[\s,;:.]/
    end

    test "is left out when there is none, and the title keeps its size" do
      assert {:ok, %{title_size: 60, description_size: nil, description: nil}} =
               ShareCard.layout(%{"title" => "Just a title"})
    end

    test "is drawn as a 1200×630 JPEG", %{site: site} do
      card = %{
        "title" => "Mishka Projects",
        "description" => @category,
        "eyebrow" => "Category",
        "site" => "Mishka Software Group",
        "host" => "cards.test"
      }

      assert {:ok, image} = drawn(site, card)
      assert {Image.width(image), Image.height(image)} == {1200, 630}
    end
  end

  describe "the title" do
    @arabic_title "تقديم ميشكا تشيليكوم، مكتبة واجهات لفينيكس ولايف فيو تُنسخ إلى مشروعك"

    test "keeps its largest size while it fits three lines, left to right and right to left" do
      for title <- ["Mishka Projects", @arabic_title] do
        assert {:ok, %{title_size: 60}} = ShareCard.layout(%{"title" => title})
      end
    end

    test "too long for three lines at any size, is set at the smallest and drawn cut", %{
      site: site
    } do
      for {title, language} <- [
            {String.duplicate("A very long title word ", 20), "en"},
            {String.duplicate("عنوان طويل جدا لهذه الصفحة ", 20), "ar"}
          ] do
        assert {:ok, %{title_size: 44, description: nil}} = ShareCard.layout(%{"title" => title})

        assert {:ok, image} = drawn(site, %{"title" => title, "language" => language})
        assert {Image.width(image), Image.height(image)} == {1200, 630}
      end
    end
  end

  describe "the description in Arabic" do
    test "is cut at the end of an Arabic sentence, with no ellipsis after it" do
      sentence =
        "هذه المكتبة مجموعة من مكونات واجهة المستخدم لفينيكس ولايف فيو تُنسخ إلى مشروعك بأمر واحد؟"

      description = sentence |> List.duplicate(12) |> Enum.join(" ")

      card = %{
        "title" => "تقديم ميشكا تشيليكوم",
        "description" => description,
        "picture" => "/uploads/site/media/cover.png"
      }

      assert {:ok, %{description_size: 21, description: shown}} = ShareCard.layout(card)
      assert shown != description
      assert String.starts_with?(description, shown)
      assert String.ends_with?(shown, "؟")
    end
  end

  describe "a page's head" do
    test "shows the card of a public page with no image of its own, once drawn", %{site: site} do
      seo = seo(site, description: "What we make.")

      head = Seo.head(seo, base: @base, card: true)
      assert value(head, "property", "og:image") == nil
      assert [job] = all_enqueued(worker: ShareCard)

      assert job.args["card"] == %{
               "title" => "About the studio",
               "description" => "What we make.",
               "site" => "Acme Studio",
               "host" => "cards.test",
               "language" => "en"
             }

      :ok = perform_job(ShareCard, job.args)
      head = Seo.head(seo, base: @base, card: true)
      url = "#{@base}/uploads/#{site.id}/share/#{job.args["key"]}.jpg"

      assert head.image == url
      assert value(head, "property", "og:image") == url
      assert value(head, "property", "og:image:width") == "1200"
      assert value(head, "property", "og:image:height") == "630"
      assert value(head, "property", "og:image:type") == "image/jpeg"
      assert value(head, "name", "twitter:card") == "summary_large_image"
      assert value(head, "name", "twitter:image") == url
      assert value(head, "name", "twitter:image:alt") == "About the studio"
    end

    test "fills {{page.image}} in a plugin's schema with the card, once drawn", %{site: site} do
      seo =
        seo(site, schema: [%{"@type" => "TechArticle", "image" => "{{page.image}}"}])

      assert [first | _site] = Seo.head(seo, base: @base, card: true).schema
      refute Map.has_key?(Jason.decode!(first), "image")

      assert [job] = all_enqueued(worker: ShareCard)
      :ok = perform_job(ShareCard, job.args)
      url = "#{@base}/uploads/#{site.id}/share/#{job.args["key"]}.jpg"

      assert [first | _site] = Seo.head(seo, base: @base, card: true).schema
      assert Jason.decode!(first) == %{"@type" => "TechArticle", "image" => url}

      plugin = Map.merge(seo, %{image: "/uploads/#{site.id}/media/cover.jpg", card: false})
      assert [first | _site] = Seo.head(plugin, base: @base, card: true).schema

      assert Jason.decode!(first) == %{
               "@type" => "TechArticle",
               "image" => "#{@base}/uploads/#{site.id}/media/cover.jpg"
             }
    end

    test "draws what the plugin adds, over the plugin's image, with the site's logo", %{
      site: site
    } do
      {:ok, _} = Settings.put("site.logo", "/images/acme.svg", site_id: site.id)

      seo =
        seo(site,
          image: "/uploads/#{site.id}/media/a/cover.jpg",
          card: %{eyebrow: "News", people: [%{name: "Mona", image: nil}], meta: ["Mar 3"]}
        )

      head = Seo.head(seo, base: @base, card: true)

      assert head.image == "#{@base}/uploads/#{site.id}/media/a/cover.jpg"
      assert [%{args: %{"card" => card}}] = all_enqueued(worker: ShareCard)
      assert card["eyebrow"] == "News"
      assert card["people"] == [%{"name" => "Mona", "image" => nil}]
      assert card["meta"] == ["Mar 3"]
      assert card["picture"] == "/uploads/#{site.id}/media/a/cover.jpg"
      assert card["logo"] == "/images/acme.svg"
    end

    test "asks for no card when the page stores an image, is kept out of an index, the plugin says no, or nobody asked",
         %{site: site} do
      stored = [[%{tag: "meta", attrs: %{"property" => "og:image"}, content: "/own.png"}]]

      Seo.head(seo(site), base: @base, card: true, layers: stored)
      Seo.head(seo(site), base: @base, card: true, restricted?: true)
      Seo.head(seo(site, card: false, image: "/plugin.png"), base: @base, card: true)
      Seo.head(seo(site), base: @base)

      assert all_enqueued(worker: ShareCard) == []
      head = Seo.head(seo(site, card: false, image: "/plugin.png"), base: @base, card: true)
      assert head.image == "#{@base}/plugin.png"
    end

    test "names the site in the page's language when Translations has its title", %{site: site} do
      {:ok, _} = Settings.put("site.languages", ["en", "ar"], site_id: site.id)
      TranslationsState.put(site.id, "ar", "Acme Studio", "استوديو أكمي")

      ar = Seo.head(seo(site, language: "ar"), base: @base, card: true)
      en = Seo.head(seo(site), base: @base, card: true)

      assert value(ar, "property", "og:site_name") == "استوديو أكمي"
      assert value(en, "property", "og:site_name") == "Acme Studio"
      assert Seo.site_name(site.id, "ar") == "استوديو أكمي"

      sites = for %{args: %{"card" => card}} <- all_enqueued(worker: ShareCard), do: card["site"]
      assert Enum.sort(sites) == ["Acme Studio", "استوديو أكمي"]
    end

    test "links the site.favicon setting as the page's icon, a path on the host it is read on", %{
      site: site
    } do
      assert link(Seo.head(seo(site), base: @base), "icon") == nil

      {:ok, _} =
        Settings.put("site.favicon", "/uploads/#{site.id}/media/a/icon.png", site_id: site.id)

      assert link(Seo.head(seo(site), base: @base), "icon") ==
               "/uploads/#{site.id}/media/a/icon.png"

      {:ok, _} =
        Settings.put("site.favicon", "https://cdn.example.com/icon.png", site_id: site.id)

      assert link(Seo.head(seo(site), base: @base), "icon") == "https://cdn.example.com/icon.png"

      for refused <- [
            "//evil.example/icon.png",
            "javascript:alert(1)",
            "https://u:p@evil.example/i.png"
          ] do
        {:ok, _} = Settings.put("site.favicon", refused, site_id: site.id)
        assert link(Seo.head(seo(site), base: @base), "icon") == nil, refused
      end
    end
  end

  # A site the runtime knows, as a booted one is — `specs/2` reads its host from `SiteState`.
  defp cached!(site) do
    :ok =
      SiteState.save(%{
        id: site.id,
        name: site.name,
        host: "cards.test",
        priority: site.priority,
        active: true,
        master: site.master
      })

    site
  end

  describe "refresh/3" do
    test "queues one look a burst of saves shares, a moment later", %{site: site} do
      for _save <- 1..3, do: assert(:ok = ShareCard.refresh(site.id, {:page, "p1"}))

      assert [job] = all_enqueued(worker: ShareCardRefreshWorker)
      assert job.args == %{"site_id" => site.id, "target" => %{"page" => "p1"}, "force" => false}
      assert DateTime.compare(job.scheduled_at, DateTime.utc_now()) == :gt
    end

    test "with force, looks now, for a record as well as a page", %{site: site} do
      target = {:record, "blog:post", %{"slug" => "hello", "lang" => "en"}}
      :ok = ShareCard.refresh(site.id, target, force: true)

      assert [job] = all_enqueued(worker: ShareCardRefreshWorker)
      assert job.args["force"]
      assert ShareCard.decode(job.args["target"]) == target
      assert DateTime.compare(job.scheduled_at, DateTime.utc_now()) != :gt
    end
  end

  describe "specs/2" do
    setup %{site: site}, do: %{site: cached!(site)}

    test "is what a visit to the page puts on its card", %{site: site} do
      page =
        create_page!(
          site_id: site.id,
          path: "/about-#{System.unique_integer([:positive])}",
          title: "About us",
          description: "What we make.",
          language: "en"
        )

      assert [spec] = ShareCard.specs(site.id, {:page, page.id})
      assert spec.title == "About us"
      assert spec.description == "What we make."
      assert spec.site == "Acme Studio"
      assert spec.host == "cards.test"
      assert spec.language == "en"
    end

    test "leaves a page that shows records to them, and shows none for a private page", %{
      site: site
    } do
      answers!(ThingSeo)

      records =
        create_page!(site_id: site.id, path: "/things/:slug", extra: %{"record" => "test:thing"})

      private = create_page!(site_id: site.id, path: "/members", permissions: ["members:read"])

      assert ShareCard.specs(site.id, {:page, records.id}) == []
      assert ShareCard.specs(site.id, {:page, private.id}) == []

      assert [%{title: title}] =
               ShareCard.specs(site.id, {:record, "test:thing", %{"slug" => "one"}})

      assert title == records.title
      assert ShareCard.specs(site.id, {:record, "test:other", %{"slug" => "one"}}) == []
    end

    test "shows none for a record no plugin answers for: its lock cannot be read", %{site: site} do
      create_page!(site_id: site.id, path: "/things/:slug", extra: %{"record" => "test:thing"})

      assert ShareCard.specs(site.id, {:record, "test:thing", %{"slug" => "one"}}) == []
    end

    test "is nothing for a site the runtime does not know" do
      assert ShareCard.specs(Ecto.UUID.generate(), {:page, Ecto.UUID.generate()}) == []
    end
  end

  describe "the refresh job" do
    setup %{site: site} do
      site = cached!(site)
      page = create_page!(site_id: site.id, path: "/team", title: "The team", language: "en")
      %{site: site, page: page}
    end

    test "queues the card's drawing when it is not drawn, and nothing once it is", %{
      site: site,
      page: page
    } do
      args = %{site_id: site.id, target: %{"page" => page.id}, force: false}

      :ok = perform_job(ShareCardRefreshWorker, args)
      assert [draw] = all_enqueued(worker: ShareCard)
      assert [%{drawn_at: nil, title: "The team"}] = ShareCard.cards(site.id, {:page, page.id})

      :ok = perform_job(ShareCard, draw.args)
      assert [%{drawn_at: drawn_at}] = ShareCard.cards(site.id, {:page, page.id})
      assert is_integer(drawn_at)

      :ok = perform_job(ShareCardRefreshWorker, args)
      assert [^draw] = all_enqueued(worker: ShareCard)
    end

    test "with force, draws it again over the file drawn before", %{site: site, page: page} do
      [spec] = ShareCard.specs(site.id, {:page, page.id})
      :ok = perform_job(ShareCard, %{site_id: site.id, key: ShareCard.key(spec), card: spec})
      [%{url: url}] = ShareCard.cards(site.id, {:page, page.id})
      file = Path.join(Application.get_env(:mishka_cms_core, :media_static_dir), url)
      File.touch!(file, 0)

      :ok =
        perform_job(ShareCardRefreshWorker, %{
          site_id: site.id,
          target: %{"page" => page.id},
          force: true
        })

      assert [redraw] = all_enqueued(worker: ShareCard)
      :ok = perform_job(ShareCard, redraw.args)
      assert [%{drawn_at: drawn_at}] = ShareCard.cards(site.id, {:page, page.id})
      assert drawn_at > 0
    end
  end

  describe "keeping the cards a page shows" do
    setup %{site: site} do
      site = cached!(site)
      page = create_page!(site_id: site.id, path: "/team", title: "The team", language: "en")
      %{site: site, page: page}
    end

    test "a look marks the page's drawn card as shown now", %{site: site, page: page} do
      [spec] = ShareCard.specs(site.id, {:page, page.id})
      file = card_file(site, ShareCard.key(spec) <> ".jpg")
      File.touch!(file, 0)

      :ok = perform_job(ShareCardRefreshWorker, %{site_id: site.id, target: %{"page" => page.id}})

      assert mtime(file) >= System.os_time(:second) - 5
      assert all_enqueued(worker: ShareCard) == []
    end

    test "and the card a plugin drew itself, which the head names", %{site: site} do
      answers!(OwnCardSeo)
      page = create_page!(site_id: site.id, path: "/own", title: "Own card", language: "en")
      file = card_file(site, "landing-own.jpg")
      File.touch!(file, 0)

      :ok = ShareCard.look(site.id, {:page, page.id})

      assert mtime(file) >= System.os_time(:second) - 5
    end

    test "keep/2 touches only a card file of the site that is there", %{site: site} do
      file = card_file(site, "kept.jpg")
      File.touch!(file, 0)
      elsewhere = card_file(create_site!(), "kept.jpg")
      File.touch!(elsewhere, 0)

      assert :ok = ShareCard.keep(site.id, "https://cards.test/uploads/#{site.id}/share/kept.jpg")
      assert mtime(file) > 0

      for url <- [
            "/uploads/#{site.id}/share/missing.jpg",
            "/uploads/#{site.id}/share/../share/kept.jpg",
            "/uploads/#{site.id}/media/kept.jpg",
            "/uploads/#{site.id}/share/kept.png",
            "/uploads/other/share/kept.jpg",
            nil
          ],
          do: assert(:ok = ShareCard.keep(site.id, url))

      assert mtime(elsewhere) == 0
      refute File.exists?(Path.join(ShareCard.dir(site.id), "missing.jpg"))
    end
  end

  describe "the sweep" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: SweptListener,
          event: ShareCard.swept_event(),
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile(ShareCard.swept_event(), :start, false)

      on_exit(fn ->
        Event.unregister(:name, SweptListener, false)
        EventHandler.do_compile(ShareCard.swept_event(), :start, false)
      end)
    end

    test "deletes the card files none of the looks since its start kept, and forgets them", %{
      site: site
    } do
      since = System.os_time(:second)
      kept = card_file(site, "kept.jpg")
      old = card_file(site, "old.jpg")
      theirs = card_file(site, "landing-old.jpg")
      unfinished = card_file(site, "half.jpg.part")
      other = card_file(site, "notes.txt")
      for file <- [old, theirs, unfinished, other], do: File.touch!(file, since - 60)
      File.touch!(kept, since)

      for key <- ~w(old kept) do
        AssetsState.save(%{
          id: site.id,
          type: "share_card:" <> key,
          value: :ready,
          hash: nil,
          updated_at: DateTime.utc_now()
        })
      end

      assert :ok = perform_job(ShareCardSweepWorker, %{site_id: site.id, since: since})

      assert File.exists?(kept) and File.exists?(other)
      refute File.exists?(old) or File.exists?(theirs) or File.exists?(unfinished)
      assert AssetsState.get_value(site.id, "share_card:old") == nil
      assert AssetsState.get_value(site.id, "share_card:kept") == :ready

      assert_received {:swept, %{site_id: site_id, removed: removed}}
      assert site_id == site.id
      assert Enum.sort(removed) == ["landing-old.jpg", "old.jpg"]
    end

    test "a site with no cards yet has nothing to delete", %{site: site} do
      assert :ok = perform_job(ShareCardSweepWorker, %{site_id: site.id, since: 0})
      assert_received {:swept, %{removed: []}}
    end

    test "runs after every other job of the queue: one a site, at the lowest priority", %{
      site: site
    } do
      {:ok, _} = Oban.insert(ShareCardSweepWorker.after_plan(site.id, 1))
      {:ok, _} = Oban.insert(ShareCardSweepWorker.after_plan(site.id, 2))

      assert [job] = all_enqueued(worker: ShareCardSweepWorker)
      assert job.priority == 9 and job.queue == "share_cards"
      assert job.args == %{"site_id" => site.id, "since" => 1}
    end
  end

  describe "the page plugin" do
    setup do
      {:ok, _} =
        Event.write(%{
          name: PageShareCard,
          event: PageShareCard.config(:__event__),
          extension: :mishka_installer,
          status: :started
        })

      :ok = EventHandler.do_compile(PageShareCard.config(:__event__), :start, false)
      on_exit(fn -> Event.unregister(:name, PageShareCard, false) end)
    end

    test "looks at a page's card again once the page is saved", %{site: site} do
      page = create_page!(site_id: site.id, title: "Saved")

      assert [job] = all_enqueued(worker: ShareCardRefreshWorker)
      assert job.args["target"] == %{"page" => page.id}
      assert job.args["site_id"] == site.id
    end
  end

  # A plugin on the head's event answering for `test:thing`, as an extension answers for its kinds.
  defp answers!(plugin) do
    {:ok, _} =
      Event.write(%{
        name: plugin,
        event: Seo.event(),
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile(Seo.event(), :start, false)

    on_exit(fn ->
      Event.unregister(:name, plugin, false)
      EventHandler.do_compile(Seo.event(), :start, false)
    end)
  end

  defp card_file(site, name) do
    file = Path.join(ShareCard.dir(site.id), name)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, "jpeg")
    file
  end

  defp mtime(file), do: File.stat!(file, time: :posix).mtime

  defp disc?(image, x, y) do
    {:ok, [r, _g, b | _]} = Image.get_pixel(image, x, y)
    r > 90 and b > 200
  end

  # What `perform/1` draws for `card`, read back.
  defp drawn(site, card) do
    key = ShareCard.key(card)
    :ok = perform_job(ShareCard, %{site_id: site.id, key: key, card: card})

    [Application.get_env(:mishka_cms_core, :media_static_dir), "uploads", site.id, "share"]
    |> Path.join()
    |> Path.join(key <> ".jpg")
    |> Image.open()
  end

  defp seo(site, overrides \\ []) do
    Map.merge(
      %{
        title: "About the studio",
        description: nil,
        image: nil,
        type: "website",
        url: "#{@base}/en/about",
        language: "en",
        tags: [],
        schema: [],
        vars: %{},
        site_id: site.id
      },
      Map.new(overrides)
    )
  end

  defp value(head, key, name) do
    Enum.find_value(head.tags, fn
      {"meta", attrs} -> {key, name} in attrs && List.keyfind(attrs, "content", 0) |> elem(1)
      _other -> nil
    end)
  end

  defp link(head, rel) do
    Enum.find_value(head.tags, fn
      {"link", attrs} -> {"rel", rel} in attrs && List.keyfind(attrs, "href", 0) |> elem(1)
      _other -> nil
    end)
  end
end
