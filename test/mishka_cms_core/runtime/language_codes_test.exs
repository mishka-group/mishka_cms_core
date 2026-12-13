# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.LanguageCodesTest do
  @moduledoc """
  What a language code says about itself, answered from Unicode CLDR through Localize: the tag it is
  stored as, the segment an address names it by, the direction it is written in, the flag it is
  drawn with and the list a picker offers. Nothing here reads a site, so the module runs async.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Languages

  describe "canonical/1" do
    test "stores what was typed as Localize's canonical tag" do
      for {typed, stored} <- [
            {"pt-br", "pt-BR"},
            {"PT-br", "pt-BR"},
            {"zh-hant", "zh-Hant"},
            {" en ", "en"},
            {"sr-latn", "sr-Latn"},
            {"ar_ae", "ar-AE"},
            {"iw", "he"}
          ] do
        assert Languages.canonical(typed) == {:ok, stored}, "#{typed} is stored #{stored}"
      end
    end

    test "refuses what is not a language a site publishes" do
      for refused <- ["xx", "und", "root", "en-u-nu-arab", "English", "", "  ", nil, 7, :en] do
        assert Languages.canonical(refused) == :error, "#{inspect(refused)} is refused"
      end
    end
  end

  describe "cast/1 and cast_master/1" do
    test "a site's list is stored canonical, once, in its own order" do
      assert Languages.cast(["en", "PT-br", "pt-BR", "zh-hant"]) ==
               {:ok, ["en", "pt-BR", "zh-Hant"]}
    end

    test "a site's list is never empty and holds only languages" do
      assert Languages.cast([]) == :error
      assert Languages.cast(["en", "xx"]) == :error
      assert Languages.cast(["en", "English"]) == :error
      assert Languages.cast("en") == :error
      refute Languages.valid?(["en", 5])
      assert Languages.valid?(["en", " AR ", "pt-br"])
    end

    test "a master's list may be empty, and holds only languages" do
      assert Languages.cast_master([]) == {:ok, []}
      assert Languages.cast_master(["AR", "iw"]) == {:ok, ["ar", "he"]}
      assert Languages.cast_master(["English"]) == :error
      assert Languages.cast_master("en") == :error
    end
  end

  describe "segment/1, leading/2 and admitted/3" do
    test "an address names a language by the lower-case form of its tag" do
      assert Languages.segment("pt-BR") == "pt-br"
      assert Languages.segment("zh-Hant") == "zh-hant"
      assert Languages.segment("en") == "en"
      assert Languages.segment(nil) == nil
    end

    test "the first segment names a language only in the form an address writes it" do
      languages = ["en", "pt-BR", "zh-Hant"]

      assert Languages.leading(["pt-br", "blog"], languages) == "pt-BR"
      assert Languages.leading(["zh-hant"], languages) == "zh-Hant"
      assert Languages.leading(["PT-BR", "blog"], languages) == nil
      assert Languages.leading(["pt-BR", "blog"], languages) == nil
      assert Languages.leading(["blog", "pt-br"], languages) == nil
      assert Languages.leading([], languages) == nil
    end

    test "a lang capture holds the language's code, any other the value as asked" do
      languages = ["en", "pt-BR"]

      assert Languages.admitted("lang", "pt-br", languages) == {:ok, "pt-BR"}
      assert Languages.admitted("lang", "pt-BR", languages) == :error
      assert Languages.admitted("lang", "xyz", languages) == :error
      assert Languages.admitted("slug", "xyz", languages) == {:ok, "xyz"}
    end
  end

  describe "known/0" do
    test "is every CLDR language and script variant, with no regional duplicate" do
      known = Languages.known()

      for code <- ~w(en ar he nb yi zh-Hant sr-Latn pa-Arab ckb eo) do
        assert code in known, "#{code} is offered"
      end

      for code <- ~w(en-AU pt-BR es-419 und root) do
        refute code in known, "#{code} is not offered"
      end

      assert known == Enum.sort(Enum.uniq(known))
    end

    test "every code offered can be stored as it is offered" do
      for code <- Languages.known() do
        assert Languages.canonical(code) == {:ok, code}, code
      end
    end
  end

  # A FLAG IS TWO REGIONAL INDICATOR SYMBOLS, which every system draws as the country's flag.
  describe "flag/1" do
    test "is the country a code names, in any case" do
      assert Languages.flag("pt-BR") == "\u{1F1E7}\u{1F1F7}"
      assert Languages.flag("en-GB") == "\u{1F1EC}\u{1F1E7}"
      assert Languages.flag("en-us") == "\u{1F1FA}\u{1F1F8}"
      assert Languages.flag(:de) == Languages.flag("de")
    end

    test "is the country CLDR gives a language as its most likely" do
      assert Languages.flag("en") == "\u{1F1FA}\u{1F1F8}"
      assert Languages.flag("pt") == "\u{1F1E7}\u{1F1F7}"
      assert Languages.flag("de") == "\u{1F1E9}\u{1F1EA}"
      assert Languages.flag("zh-Hant") == "\u{1F1F9}\u{1F1FC}"
    end

    test "a bare ar draws the United Arab Emirates, and a named country still wins" do
      assert Languages.flag("ar") == "\u{1F1E6}\u{1F1EA}"
      assert Languages.flag("ar-SA") == "\u{1F1F8}\u{1F1E6}"
    end

    test "is a globe for a language of no one country, and for what is not a language" do
      globe = "\u{1F310}"

      assert Languages.flag("eo") == globe
      assert Languages.flag("xx") == globe
      assert Languages.flag(nil) == globe
    end

    test "every language a picker offers is drawn with two regional indicators or a globe" do
      globe = Languages.flag(nil)

      for code <- Languages.known(), flag = Languages.flag(code), flag != globe do
        assert length(String.to_charlist(flag)) == 2, code
      end
    end
  end

  describe "direction/1" do
    # A language is written right to left because of its script, and one language can be written
    # in two scripts: the answer comes from the script CLDR gives the code.
    test "reads the script of the code, named or likely" do
      for rtl <-
            ~w(pa-Arab az-Arab uz-Arab ha-Arab ms-Arab ks syr nqo rhg mzn lrc ar he he ur fa) do
        assert Languages.direction(rtl) == "rtl", "#{rtl} is written right to left"
      end

      for ltr <- ["sd-Deva", "en-GB", "pt-BR", "zh-Hant", "nb", "en", nil] do
        assert Languages.direction(ltr) == "ltr", "#{inspect(ltr)} is written left to right"
      end
    end

    test "is left to right for a code CLDR does not know" do
      assert Languages.direction("xx") == "ltr"
      assert Languages.direction("not a language") == "ltr"
      assert Languages.direction("") == "ltr"
    end
  end
end
