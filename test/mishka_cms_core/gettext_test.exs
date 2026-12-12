# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.GettextTest do
  use ExUnit.Case, async: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Test.SiteGettext

  @sites ".input {$count :number}\n.match $count\none {{{$count} site}}\n* {{{$count} sites}}"

  setup do
    Gettext.put_locale(MishkaCmsCore.Gettext, "de")
    :ok
  end

  test "names the site's backend from :gettext_backend" do
    assert MishkaCmsCore.Gettext.site_backend() == SiteGettext
  end

  test "reads a word the core has no translation for from the site's catalog" do
    assert gettext("Finishing up") == "Abschließen"
    assert dgettext("mishka_gervaz", "something went wrong.") == "etwas ist schiefgelaufen."
  end

  test "reads plural forms from the site's catalog" do
    assert gettext(@sites, count: 1) == "1 Website"
    assert gettext(@sites, count: 3) == "3 Websites"
  end

  test "a word the site has not translated reads as its text, behind the test marker" do
    assert gettext("Compiling the site runtime") == "[de] Compiling the site runtime"
  end

  test "the site's catalog follows the core's locale, not the site backend's own" do
    Gettext.put_locale(SiteGettext, "en")

    assert gettext("Finishing up") == "Abschließen"
  end

  test "English reads the English text" do
    Gettext.put_locale(MishkaCmsCore.Gettext, "en")

    assert gettext("Finishing up") == "Finishing up"
  end

  describe "the libraries follow the site's catalog" do
    test "MishkaGervaz, MishkaSlug and Mishka Pay pick the core with no config of their own" do
      assert MishkaGervaz.Messages.gettext_backend() == MishkaCmsCore.Gettext
      assert MishkaSlug.Messages.gettext_backend() == MishkaCmsCore.Gettext
    end

    test "a MishkaSlug error reads through the core in the reader's locale" do
      assert MishkaSlug.Messages.error(:empty) ==
               "[de] has no letters or digits to make a slug from"
    end

    test "a MishkaGervaz word reads from the site's catalog" do
      assert MishkaGervaz.Messages.translate_text("something went wrong.") ==
               "etwas ist schiefgelaufen."
    end
  end
end
