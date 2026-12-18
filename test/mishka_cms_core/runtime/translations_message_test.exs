# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.TranslationsMessageTest do
  @moduledoc """
  `t/1` writes a row's MF2 message in the reader's language with its plural forms and digits, finds
  the row along the language's chain, and a message that does not parse, or reads a binding its key
  does not pass, is refused when it is saved.

  Not async: the translation cache and the call counts of `Localize.Message.parse/2` and
  `Localize.Locale.fallback_chain/2` are the node's.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.{Languages, Message, Translation, Translations}
  alias MishkaCmsCore.Runtime.States.TranslationsState
  alias MishkaCmsCore.Settings

  @moduletag :integration

  @plural """
  .input {$count :number}
  .match $count
  one {{Read {$count} post}}
  * {{Read {$count} posts}}
  """

  @arabic """
  .input {$count :number}
  .match $count
  zero {{zero {$count}}}
  one {{one {$count}}}
  two {{two {$count}}}
  few {{few {$count}}}
  many {{many {$count}}}
  * {{other {$count}}}
  """

  defp unique(label), do: "#{label} #{System.unique_integer([:positive])}"

  defp cache!(site_id, language, key, value) do
    :ok = TranslationsState.put(site_id, language, key, value)
    on_exit(fn -> TranslationsState.put(site_id, language, key, nil) end)
  end

  defp reading(language, site), do: Languages.speak(language) && Translations.put_site(site.id)

  describe "plural forms" do
    test "an en row's one and other forms" do
      site = create_site_in!(["en"])
      key = unique("Read %{count} posts")
      cache!(site.id, "en", key, @plural)
      reading("en", site)

      assert unmarked(Translations.translate(key, count: 1)) == "Read 1 post"
      assert unmarked(Translations.translate(key, count: 5)) == "Read 5 posts"
    end

    test "an ar row's six forms, each for its count" do
      site = create_site_in!(["en", "ar"])
      key = unique("%{count} items")
      cache!(site.id, "ar", key, @arabic)
      reading("ar", site)

      for {count, form} <- [
            {0, "zero"},
            {1, "one"},
            {2, "two"},
            {3, "few"},
            {11, "many"},
            {100, "other"}
          ] do
        assert unmarked(Translations.translate(key, count: count)) == "#{form} #{count}",
               "#{count}"
      end
    end

    test "a number is written in the locale's digits" do
      site = create_site_in!(["en", "ar-SA"])
      key = unique("%{count} items")
      cache!(site.id, "ar-SA", key, ".input {$count :number}\n{{{$count} عنصر}}")
      reading("ar-SA", site)

      assert unmarked(Translations.translate(key, count: 12)) == "١٢ عنصر"
    end

    test "a Persian number is written in Extended Arabic-Indic digits, unlike Arabic" do
      site = create_site_in!(["en", "fa"])
      key = unique("%{count} items")
      cache!(site.id, "fa", key, ".input {$count :number}\n{{{$count} مورد}}")
      reading("fa", site)

      assert unmarked(Translations.translate(key, count: 12)) == "\u06F1\u06F2 مورد"
    end
  end

  describe "a key with no row" do
    test "is its own text with %{name} filled in" do
      site = create_site_in!(["en"])
      reading("en", site)
      key = unique("Read %{count} posts")

      assert Translations.translate(key, count: 3) == String.replace(key, "%{count}", "3")
    end

    test "a literal brace is text, not MF2" do
      site = create_site_in!(["en"])
      reading("en", site)
      key = unique("must be one of {a, b}: %{value}")

      assert Translations.translate(key, value: "c") == String.replace(key, "%{value}", "c")
    end

    test "a row that reads a binding the call does not pass renders the key" do
      site = create_site_in!(["en"])
      key = unique("Hello %{name}")
      cache!(site.id, "en", key, "Hi {$name}")
      reading("en", site)

      assert Translations.translate(key) == key
    end
  end

  # #204: the site's rows along the chain first, then the global ones, then the key.
  describe "the language chain" do
    test "a fr-CA page shows the fr word, its own when there is one, else the key" do
      site = create_site_in!(["en", "fr", "fr-CA"])
      reading("fr-CA", site)
      key = unique("Categories")

      assert Translations.translate(key) == key

      cache!(site.id, "fr", key, "Catégories")
      assert Translations.translate(key) == "Catégories"

      cache!(site.id, "fr-CA", key, "Catégories (CA)")
      assert Translations.translate(key) == "Catégories (CA)"
    end

    test "a site's fr row beats a global fr-CA row, and a global fr row beats the key" do
      site = create_site_in!(["en", "fr", "fr-CA"])
      reading("fr-CA", site)
      key = unique("Tags")

      cache!(nil, "fr", key, "Étiquettes globales")
      assert Translations.translate(key) == "Étiquettes globales"

      cache!(nil, "fr-CA", key, "Étiquettes CA globales")
      cache!(site.id, "fr", key, "Étiquettes du site")
      assert Translations.translate(key) == "Étiquettes du site"
    end

    test "a language the site does not publish is never read, even from a global row" do
      site = create_site_in!(["en", "fr-CA"])
      key = unique("Archive")
      cache!(nil, "fr", key, "Archives")

      assert TranslationsState.chain(site.id, "fr-CA") == ["fr-CA"]
      reading("fr-CA", site)
      assert Translations.translate(key) == key
    end

    test "two sites get their own chains from the same global rows" do
      both = create_site_in!(["en", "fr", "fr-CA"])
      only_ca = create_site_in!(["en", "fr-CA"])
      key = unique("Search")
      cache!(nil, "fr", key, "Rechercher")

      assert TranslationsState.chain(both.id, "fr-CA") == ["fr-CA", "fr"]
      assert TranslationsState.chain(only_ca.id, "fr-CA") == ["fr-CA"]

      reading("fr-CA", both)
      assert Translations.translate(key) == "Rechercher"
      reading("fr-CA", only_ca)
      assert Translations.translate(key) == key
    end

    test "a site's new list of languages gives a new chain" do
      site = create_site_in!(["en", "fr-CA"])
      assert TranslationsState.chain(site.id, "fr-CA") == ["fr-CA"]

      {:ok, _} = Settings.put("site.languages", ["en", "fr", "fr-CA"], site_id: site.id)
      assert TranslationsState.chain(site.id, "fr-CA") == ["fr-CA", "fr"]
    end

    test "a regional code the site stores is the one read" do
      site = create_site_in!(["en", "pt-BR"])
      assert TranslationsState.chain(site.id, "pt-BR") == ["pt-BR"]
    end

    test "a host that supports fewer locales still falls back to the language the site publishes" do
      supported = Localize.supported_locales()
      :ok = Localize.put_supported_locales([:en, :fr])

      on_exit(fn ->
        :ok = Localize.put_supported_locales(supported)
        TranslationsState.languages_changed()
      end)

      TranslationsState.languages_changed()
      site = create_site_in!(["fr", "pt-BR"])

      assert TranslationsState.chain(site.id, "pt-AO") == ["pt-BR"]
    end
  end

  # The render path: the message is parsed when it is cached, the chain when it is first asked.
  test "a page with 50 t/1 calls parses nothing, builds no chain and makes no query" do
    site = create_site_in!(["en", "fr", "fr-CA"])
    keys = for n <- 1..50, do: unique("Word #{n} %{count}")
    for key <- keys, do: cache!(site.id, "fr", key, "Mot {$count}")
    reading("fr-CA", site)
    _warm = Translations.translate(hd(keys), count: 1)

    parse = {Localize.Message, :parse, 2}
    chain = {Localize.Locale, :fallback_chain, 2}
    for mfa <- [parse, chain], do: :erlang.trace_pattern(mfa, true, [:call_count])

    on_exit(fn ->
      for mfa <- [parse, chain], do: :erlang.trace_pattern(mfa, false, [:call_count])
    end)

    queries =
      count_queries(fn ->
        for key <- keys, do: assert(unmarked(Translations.translate(key, count: 2)) == "Mot 2")
      end)

    assert {:call_count, 0} = :erlang.trace_info(parse, :call_count)
    assert {:call_count, 0} = :erlang.trace_info(chain, :call_count)
    assert queries == 0
  end

  describe "saving a value" do
    setup do
      site = create_site_in!(["en", "fr"])
      key = unique("Read %{count} posts")

      {:ok, row} =
        Translation
        |> Ash.Changeset.for_create(:master_create, %{key: key, language: "fr", site_id: site.id},
          authorize?: false
        )
        |> Ash.create()

      on_exit(fn -> TranslationsState.put(site.id, "fr", key, nil) end)
      %{site: site, row: row}
    end

    test "a plural message is kept, and %{name} is stored as MF2", %{row: row} do
      assert {:ok, %{value: "Lire {$count} articles"}} =
               write(row, :master_update, "Lire %{count} articles")

      assert {:ok, %{value: stored}} = write(row, :master_update, @plural)
      assert stored == String.trim(@plural)
    end

    test "an unclosed brace is refused with the parser's reason, for a master and a site admin",
         %{
           row: row,
           site: site
         } do
      for {action, tenant} <- [{:master_update, nil}, {:update, site.id}] do
        assert {:error, error} = write(row, action, "Read {$count posts", tenant)
        assert Exception.message(error) =~ "is not a valid MF2 message"

        # The parser's reason is the message's `detail`, which the form's error translation fills in.
        assert [%{field: :value, vars: vars}] = error.errors
        assert vars[:detail] =~ "Read {$count posts"
      end
    end

    test "a binding its key does not pass is refused, for a master and a site admin", %{
      row: row,
      site: site
    } do
      for {action, tenant} <- [{:master_update, nil}, {:update, site.id}] do
        assert {:error, error} = write(row, action, "Read {$cnt} posts", tenant)
        assert [%{field: :value, vars: vars}] = error.errors
        assert vars[:name] == "cnt"
      end
    end
  end

  # THE EXAMPLE OF THE `Translation` MODULEDOC, word for word, read the way a page reads it.
  describe "the plural example of the docs" do
    @docs_en """
    .input {$count :number}
    .match $count
    one {{{$count} post}}
    *   {{{$count} posts}}
    """

    @docs_ar """
    .input {$count :number}
    .match $count
    zero {{لا توجد مقالات}}
    one  {{مقالة واحدة}}
    two  {{مقالتان}}
    few  {{{$count} مقالات}}
    many {{{$count} مقالة}}
    *    {{{$count} مقالة}}
    """

    test "is the text the moduledoc shows, and parses" do
      {:docs_v1, _, _, _, %{"en" => moduledoc}, _, _} = Code.fetch_docs(Translation)

      for message <- [@docs_en, @docs_ar] do
        assert {:ok, %Localize.Message.Parsed{}} = Message.parse(message)

        indented =
          message |> String.split("\n", trim: true) |> Enum.map_join("\n", &("    " <> &1))

        assert moduledoc =~ indented
      end
    end

    test "an English and an Arabic page read their forms, in their digits" do
      site = create_site_in!(["en", "ar", "ar-SA"])
      key = unique("%{count} posts")
      cache!(site.id, "en", key, @docs_en)
      cache!(site.id, "ar", key, @docs_ar)

      reading("en", site)
      assert unmarked(Translations.translate(key, count: 1)) == "1 post"
      assert unmarked(Translations.translate(key, count: 3)) == "3 posts"

      reading("ar", site)

      for {count, text} <- [
            {0, "لا توجد مقالات"},
            {1, "مقالة واحدة"},
            {2, "مقالتان"},
            {3, "3 مقالات"},
            {11, "11 مقالة"},
            {100, "100 مقالة"}
          ] do
        assert unmarked(Translations.translate(key, count: count)) == text, "#{count}"
      end

      reading("ar-SA", site)
      assert unmarked(Translations.translate(key, count: 3)) == "٣ مقالات"
    end

    test "the template the Translate window offers parses, saves and reads each form" do
      template = Message.plural_template("%{count} posts", "ar")
      assert {:ok, parsed} = Message.parse(template)
      assert Message.variables(parsed) == ["count"]

      site = create_site_in!(["en", "ar"])
      key = unique("%{count} posts")
      on_exit(fn -> TranslationsState.put(site.id, "ar", key, nil) end)

      {:ok, row} =
        Translation
        |> Ash.Changeset.for_create(:master_create, %{key: key, language: "ar", site_id: site.id},
          authorize?: false
        )
        |> Ash.create()

      assert {:ok, saved} = write(row, :master_update, Message.plural_template(key, "ar"))
      assert saved.value == Message.plural_template(key, "ar")
    end
  end

  test "Message.variables/1 names what a message reads, not what it declares" do
    {:ok, parsed} =
      Message.parse(".input {$count :number}\n.local $x = {$count :number}\n{{{$x} by {$name}}}")

    assert Message.variables(parsed) == ["count", "name"]

    {:ok, repeated} = Message.parse("{$total} of {$limit}, {$total} again")
    assert Message.variables(repeated) == ["limit", "total"]
  end

  defp write(row, action, value, tenant \\ nil) do
    row
    |> Ash.Changeset.for_update(action, %{value: value}, authorize?: false, tenant: tenant)
    |> Ash.update()
  end

  defp count_queries(fun) do
    ref = make_ref()
    parent = self()
    handler = "translations-message-#{inspect(ref)}"
    event = [:mishka_cms_core, :repo, :query]

    :ok =
      :telemetry.attach(
        handler,
        event,
        fn _e, _m, _md, _c -> send(parent, {:query, ref}) end,
        nil
      )

    fun.()
    :telemetry.detach(handler)
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      {:query, ^ref} -> count(ref, n + 1)
    after
      0 -> n
    end
  end
end
