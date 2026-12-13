# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.LocalizedTest do
  @moduledoc """
  `MishkaCmsCore.Localized`: each kind of value in the reader's language, English when the
  language's data is not there, and `""` for what none of them can write.

  English ships with `Localize`, so most of these read no downloaded data. The Localize locale the
  reader's language comes from is the test process's own, so each test sets it and the module runs
  async.
  """
  use ExUnit.Case, async: true
  alias MishkaCmsCore.Localized

  setup do
    :ok = MishkaCmsCore.Runtime.Languages.speak("en")
    :ok
  end

  test "dates, times and both in a CLDR format" do
    assert Localized.date(~D[2025-07-03]) == "Jul 3, 2025"
    assert Localized.date(~D[2025-07-03], :full) == "Thursday, July 3, 2025"
    assert Localized.date(~U[2025-07-03 18:04:00Z], :MMMd) == "Jul 3"
    assert Localized.date(~N[2025-07-03 18:04:00], :yMMMM) == "July 2025"
    assert Localized.time(~T[18:04:00], :Hm) == "18:04"
    assert Localized.time(~U[2025-07-03 18:04:00Z]) == "6:04 PM"
    assert Localized.datetime(~U[2025-07-03 18:04:00Z], :MMMdHm) == "Jul 3, 18:04"
  end

  test "how long ago, in the largest unit that says it" do
    now = ~U[2025-07-03 18:00:00Z]
    ago = &Localized.ago(DateTime.add(now, &1), relative_to: now)

    assert ago.(0) == "now"
    assert ago.(-20) == "20 seconds ago"
    assert ago.(-150) == "3 minutes ago"
    assert ago.(-5 * 3600) == "5 hours ago"
    assert ago.(-86_400) == "yesterday"
    assert ago.(-3 * 86_400) == "3 days ago"
    assert ago.(2 * 86_400) == "in 2 days"

    assert Localized.ago(DateTime.add(now, -3 * 3600), relative_to: now, format: :narrow) ==
             "3h ago"

    assert Localized.ago(~N[2025-07-03 10:00:00], relative_to: ~N[2025-07-03 12:00:00]) ==
             "2 hours ago"

    assert Localized.ago(DateTime.add(now, -1500 * 86_400), relative_to: now, format: :narrow) ==
             "4y ago"
  end

  # Saudi Arabian Arabic's CLDR data is downloaded into priv/localize the first time a test reads it. It
  # writes Arabic-Indic digits, which CLDR's relative-time patterns already hold.
  test "a count in how long ago is written in the language's own digits" do
    now = ~U[2025-07-03 18:00:00Z]
    arabic_indic = ~r/[\x{0660}-\x{0669}]/u

    for seconds <- [-26, -3 * 3600, -3 * 86_400] do
      ago = Localized.ago(DateTime.add(now, seconds), relative_to: now, locale: "ar-SA")
      assert ago =~ arabic_indic, ago
      refute ago =~ ~r/[0-9]/, ago
    end

    assert Localized.number(1284, locale: "ar-SA") == "\u0661\u066C\u0662\u0668\u0664"
  end

  # Persian writes Extended Arabic-Indic digits (U+06F0..U+06F9), a different set from Arabic's
  # Arabic-Indic digits (U+0660..U+0669), so a test that only checks Arabic cannot tell the two apart.
  test "Persian writes its own digits, not Arabic-Indic and not ASCII" do
    now = ~U[2025-07-03 18:00:00Z]
    extended = ~r/[\x{06F0}-\x{06F9}]/u

    assert Localized.number(1284, locale: "fa") == "\u06F1\u066C\u06F2\u06F8\u06F4"

    for text <- [
          Localized.ago(DateTime.add(now, -3 * 3600), relative_to: now, locale: "fa"),
          Localized.date(~D[2025-07-03], :yMMMd, locale: "fa")
        ] do
      assert text =~ extended, text
      refute text =~ ~r/[0-9\x{0660}-\x{0669}]/u, text
    end
  end

  # The field this reads was named `cldr_locale_id` before Localize 1.12, and a wider requirement let
  # a host lock an older Localize: every value then read in English with no error.
  test "a language other than English is formatted in it" do
    assert {:ok, %Localize.LanguageTag{matched_locale_id: :de}} = Localize.validate_locale("de")
    assert Localized.number(1284.5, locale: "de") == "1.284,5"
    assert Localized.date(~D[2025-07-03], :MMMd, locale: "de") == "3. Juli"
  end

  test "numbers, short numbers and lists" do
    assert Localized.number(1284) == "1,284"
    assert Localized.number(Decimal.new("1234.5")) == "1,234.5"
    assert Localized.number(0.456, format: :percent) == "46%"
    assert Localized.compact(999) == "999"
    assert Localized.compact(8429) == "8.4K"
    assert Localized.compact(1_240_000) == "1.2M"
    assert Localized.list([]) == ""
    assert Localized.list(["French"]) == "French"
    assert Localized.list(["French", "Arabic"]) == "French and Arabic"
    assert Localized.list(["a", "b", "c"]) == "a, b, and c"
    assert Localized.list(["a", "b"], list_style: :or) == "a or b"
  end

  test "language names, and a sort by the language's alphabet" do
    assert Localized.language("ar") == "Arabic"
    assert Localized.language("pt-BR") == "Brazilian Portuguese"
    assert Localized.language("ar-AE") == "Arabic (United Arab Emirates)"
    assert Localized.language("xx") == nil

    assert Localized.sort(["Swedish", "french", "Ängel", "English"]) ==
             ["Ängel", "English", "french", "Swedish"]
  end

  test "the reader's language is the process's, else :locale" do
    :ok = MishkaCmsCore.Runtime.Languages.speak("de")

    assert Localized.number(1284.5) == "1.284,5"
    assert Localized.number(1284.5, locale: "en") == "1,284.5"
  end

  test "a :locale CLDR does not know writes in the process's language" do
    for locale <- ["xx", "tlh", "not a language", ""] do
      assert Localized.date(~D[2025-07-03], :medium, locale: locale) == "Jul 3, 2025"
      assert Localized.number(1284, locale: locale) == "1,284"
    end
  end

  describe "gervaz_date/2" do
    test "a format that names a month or a weekday is written in the reader's language" do
      assert Localized.gervaz_date(~D[2026-08-13], "%b %d, %Y") == "Aug 13, 2026"
      assert Localized.gervaz_date(~U[2026-08-13 18:04:00Z], "%b %d, %Y") == "Aug 13, 2026"

      :ok = MishkaCmsCore.Runtime.Languages.speak("de")
      assert Localized.gervaz_date(~D[2026-08-13], "%b %d, %Y") == "13. Aug. 2026"
      assert Localized.gervaz_date(~D[2026-08-13], "%A %B %-d") =~ "Donnerstag"
    end

    test "a format of numbers alone stays as written, in every language" do
      :ok = MishkaCmsCore.Runtime.Languages.speak("de")

      assert Localized.gervaz_date(~D[2026-08-13], "%Y-%m-%d") == "2026-08-13"

      assert Localized.gervaz_date(~U[2026-08-13 18:04:00Z], "%Y-%m-%d %H:%M") ==
               "2026-08-13 18:04"
    end

    test "is empty for what is not a date or a time" do
      assert Localized.gervaz_date(nil, "%b %d") == ""
      assert Localized.gervaz_date("2026-08-13", "%b %d") == ""
    end

    test "is the hook the core gives MishkaGervaz" do
      assert MishkaCmsCore.Application.put_gervaz_date_formatter() == :ok

      assert Application.get_env(:mishka_gervaz, :date_formatter) ==
               {MishkaCmsCore.Localized, :gervaz_date}
    end
  end

  describe "sort_by/3" do
    test "orders by the reader's alphabet, accents beside their letter" do
      sites = for name <- ["Zoe", "élan", "eagle"], do: %{name: name}

      assert Enum.map(Localized.sort_by(sites, & &1.name, locale: "en"), & &1.name) ==
               ["eagle", "élan", "Zoe"]
    end

    test "puts å, ä and ö after z in Swedish" do
      names = ["ögon", "zebra", "äpple", "apa", "åsna"]

      assert Localized.sort_by(names, & &1, locale: "sv") == [
               "apa",
               "zebra",
               "åsna",
               "äpple",
               "ögon"
             ]

      assert Localized.sort_by(names, & &1, locale: "en") == [
               "apa",
               "äpple",
               "åsna",
               "ögon",
               "zebra"
             ]
    end

    test "reads the process's language when no :locale is given" do
      :ok = MishkaCmsCore.Runtime.Languages.speak("sv")

      assert Localized.sort_by(["ö", "z"], & &1) == ["z", "ö"]
    end

    test "places an item with no name first, and sorts an empty list" do
      assert Localized.sort_by([%{name: "b"}, %{name: nil}], & &1.name) == [
               %{name: nil},
               %{name: "b"}
             ]

      assert Localized.sort_by([], & &1) == []
    end
  end

  test "a value none of them can write reads as an empty string" do
    assert Localized.date(nil) == ""
    assert Localized.date("2025-07-03") == ""
    assert Localized.time(~D[2025-07-03]) == ""
    assert Localized.datetime(~D[2025-07-03]) == ""
    assert Localized.ago(nil) == ""
    assert Localized.number("12") == ""
    assert Localized.list(nil) == ""
    assert Localized.language(nil) == nil
    assert Localized.unmark(nil) == ""
  end

  describe "unmark/1" do
    test "takes out every bidi isolate and leaves the rest of the text as it is" do
      marked = "\u2066a\u2069 \u2067عربي\u2069 \u2068GitHub\u2069 \u200Fmark"

      assert Localized.unmark(marked) == "a عربي GitHub \u200Fmark"
    end

    test "is what a page message is without its marks" do
      label = Gettext.gettext(MishkaCmsCore.Gettext, "Continue with {$provider}", provider: "x")

      assert label =~ "\u2068"
      assert Localized.unmark(label) == "Continue with x"
    end
  end
end
