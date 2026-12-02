# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.GettextTest do
  use ExUnit.Case, async: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Test.SiteGettext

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
    assert ngettext("%{count} site", "%{count} sites", 1) == "1 Website"
    assert ngettext("%{count} site", "%{count} sites", 3) == "3 Websites"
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

  describe "route/1" do
    test "points a library's backend at the core when the site named none" do
      app = :mishka_cms_core_route_test_unnamed
      on_exit(fn -> Application.delete_env(app, :gettext_backend) end)

      assert MishkaCmsCore.Gettext.route(app) == :ok
      assert Application.fetch_env!(app, :gettext_backend) == MishkaCmsCore.Gettext
    end

    test "keeps the backend the site named for the library" do
      app = :mishka_cms_core_route_test_named
      Application.put_env(app, :gettext_backend, SiteGettext)
      on_exit(fn -> Application.delete_env(app, :gettext_backend) end)

      assert MishkaCmsCore.Gettext.route(app) == :ok
      assert Application.fetch_env!(app, :gettext_backend) == SiteGettext
    end

    test "MishkaSlug's errors read from the site's catalog once the core starts" do
      assert MishkaSlug.Messages.gettext_backend() == MishkaCmsCore.Gettext

      assert MishkaSlug.Messages.error(:empty) ==
               "[de] has no letters or digits to make a slug from"
    end
  end
end
