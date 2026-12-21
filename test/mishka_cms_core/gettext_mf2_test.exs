# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.GettextMF2Test do
  @moduledoc """
  `MishkaCmsCore.Gettext` formats MessageFormat 2 messages (`MishkaCmsCore.Gettext.Interpolation`):
  a plain word, a `{$name}` binding, one `.match` message for plural forms, numbers and dates
  written by the message in the reader's language, an escaped brace, and `Localized.plain/3` for
  text that is not a page. A word the core has no translation for is read from the site's backend
  (`MishkaCmsCore.Test.SiteGettext`, which names the same interpolation), and the test config's
  `:gettext_marks_untranslated` marks what neither holds.
  """
  use ExUnit.Case, async: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Accounts.AuthRateLimit
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Languages

  @seconds ".input {$count :number}\n.match $count\none {{Try again in {$count} second.}}\n* {{Try again in {$count} seconds.}}"

  setup do
    :ok = Languages.speak("en")
  end

  test "a plain word reads as it is" do
    assert gettext("Finishing up") == "Finishing up"
  end

  test "a {$name} binding is filled in, isolated for the reader's direction" do
    assert gettext("Continue with {$provider}", provider: "GitHub") ==
             "Continue with \u2068GitHub\u2069"
  end

  test "a .match message picks the English form for the count, with no marks on a declared number" do
    assert gettext(@seconds, count: 1) == "Try again in 1 second."
    assert gettext(@seconds, count: 5) == "Try again in 5 seconds."
  end

  test "the site's catalogue picks each of Arabic's six forms" do
    :ok = Languages.speak("ar")

    forms = for count <- [0, 1, 2, 3, 11, 100], do: strip(gettext(@seconds, count: count))

    assert forms == [
             "حاول الآن",
             "حاول بعد ثانية",
             "حاول بعد ثانيتين",
             "حاول بعد 3 ثوان",
             "حاول بعد 11 ثانية",
             "حاول بعد 100 ثانية"
           ]
  end

  test "a number and a date inside a message are written in the reader's language" do
    :ok = Languages.speak("de")

    assert gettext("{$n :number} items", n: 1234.5) == "[de] 1.234,5 items"
    assert gettext("on {$d :date length=long}", d: ~D[2025-07-03]) == "[de] on 3. Juli 2025"
  end

  test "an escaped brace is a brace, through the backend and through a gervaz label" do
    assert gettext("This handler has no code. It must end in \\{:noreply, socket\\}.") ==
             "This handler has no code. It must end in {:noreply, socket}."

    assert MishkaGervaz.Messages.translate_text("Use \\{@uploads.avatar\\} here.") ==
             "Use {@uploads.avatar} here."
  end

  describe "a gervaz DSL string with a %{name} placeholder" do
    test "a paged table's default page line fills the page and the number of pages" do
      line = fn total_pages ->
        %{__changed__: nil, page: 2, total_pages: total_pages, total_count: 50, inner_block: []}
        |> MishkaGervaz.UIAdapters.Tailwind.pagination_container()
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()
        |> strip()
      end

      assert line.(5) =~ "Page 2 of 5"
      assert line.(nil) =~ "Page 2 of ?"
    end

    test "a bulk confirm fills its count, and keeps %{count} when there is none" do
      assert strip(MishkaGervaz.Helpers.resolve_bulk_confirm("Delete %{count} posts?", 3)) ==
               "Delete 3 posts?"

      assert MishkaGervaz.Helpers.resolve_bulk_confirm("Delete %{count} posts?", nil) ==
               "Delete %{count} posts?"
    end

    test "a page_info_format with %{count} reads the count" do
      assert strip(MishkaGervaz.Messages.translate_text("Showing %{count} emails", count: 7)) ==
               "Showing 7 emails"
    end
  end

  test "a Gettext %{name} message (Ecto's, Ash's) still fills its binding" do
    assert dgettext("errors", "should be at least %{count} character(s)", count: 3) =~
             ~r/^should be at least \x{2068}?3\x{2069}? character\(s\)$/u
  end

  describe "Localized.plain/3" do
    test "formats the same message with no bidi isolates" do
      text =
        Localized.plain("default", gettext_noop("Continue with {$provider}"), provider: "متجر")

      assert text == "Continue with متجر"
      assert text == Localized.unmark(text)
    end

    test "keeps the isolates a binding's own value carries, and adds none around it" do
      value = "\u2067متجر\u2069 Acme"

      assert Localized.plain("default", gettext_noop("Continue with {$provider}"),
               provider: value
             ) ==
               "Continue with " <> value

      assert gettext("Continue with {$provider}", provider: value) =~
               "\u2068" <> value <> "\u2069"
    end

    test "translates in the reader's language, from the site's catalogue too" do
      :ok = Languages.speak("ar")

      assert Localized.plain("default", @seconds, count: 3) == "حاول بعد 3 ثوان"
    end

    test "formats a .match message no catalogue translates, the marker in front of the text" do
      :ok = Languages.speak("ar")

      files =
        ".input {$count :number}\n.match $count\none {{{$count} file left.}}\n* {{{$count} files left.}}"

      assert Localized.plain("default", files, count: 1) == "[ar] 1 file left."
      assert Localized.plain("default", files, count: 3) == "[ar] 3 files left."
    end

    test "keeps the untranslated marker of the tests" do
      :ok = Languages.speak("de")

      assert Localized.plain("default", gettext_noop("Continue with {$provider}"), provider: "x") ==
               "[de] Continue with x"
    end

    test "an API's rate refusal says how long to wait with no marks" do
      :ok = Languages.speak("ar")
      limited = %{action: :sign_in, key: :ip, retry_after: 3}

      assert AuthRateLimit.describe(limited, plain: true).text == "حاول بعد 3 ثوان"
    end
  end

  test "two processes read in their own languages at the same time" do
    readers =
      for language <- ["de", "ar", "en"] do
        Task.async(fn ->
          :ok = Languages.speak(language)
          {language, Localized.unmark(gettext(@seconds, count: 2)), gettext("Finishing up")}
        end)
      end

    assert Task.await_many(readers) == [
             {"de", "[de] Try again in 2 seconds.", "Abschließen"},
             {"ar", "حاول بعد ثانيتين", "[ar] Finishing up"},
             {"en", "Try again in 2 seconds.", "Finishing up"}
           ]
  end

  defp strip(text), do: Localized.unmark(text)
end
