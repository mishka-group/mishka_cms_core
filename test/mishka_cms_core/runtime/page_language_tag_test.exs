# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.PageLanguageTagTest do
  @moduledoc """
  A page's language is stored as its canonical tag, whoever writes it, and a code that is not a
  language is refused on the field (`MishkaCmsCore.Runtime.Resources.Changes.CanonicalLanguage`).
  The address of an edition names the language by the lower-case form of the tag, so `pt-BR`
  lives at `/pt-br/...`.
  """
  use MishkaCmsCore.DataCase, async: true

  alias MishkaCmsCore.Runtime.{Page, PageEditions}

  @moduletag :integration

  setup do
    site = create_site!()

    %{
      site: site,
      master: create_user_with_permissions!(["*"]),
      tenant: create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    }
  end

  defp attrs(language) do
    n = System.unique_integer([:positive])
    %{title: "About #{n}", path: "/about-#{n}", language: language}
  end

  defp create_as(:tenant, ctx, language) do
    Page
    |> Ash.Changeset.for_create(:create, attrs(language), actor: ctx.tenant, tenant: ctx.site.id)
    |> Ash.create()
  end

  defp create_as(:master, ctx, language) do
    Page
    |> Ash.Changeset.for_create(:master_create, Map.put(attrs(language), :site_id, ctx.site.id),
      actor: ctx.master
    )
    |> Ash.create()
  end

  for actor <- [:tenant, :master] do
    test "a #{actor} writes a language in any case and it is stored as its tag", ctx do
      assert {:ok, %Page{language: "pt-BR"}} = create_as(unquote(actor), ctx, "PT-br")
      assert {:ok, %Page{language: "zh-Hant"}} = create_as(unquote(actor), ctx, "zh-hant")
    end

    test "a #{actor} cannot store what is not a language", ctx do
      for refused <- ["xx", "English", "en-u-nu-arab"] do
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 create_as(unquote(actor), ctx, refused)

        assert Enum.any?(errors, &(&1.field == :language)), "#{refused} is refused on :language"
      end
    end
  end

  test "an update stores the tag too", %{site: site} do
    page = create_page!(site_id: site.id, language: "en")

    updated =
      page
      |> Ash.Changeset.for_update(:update, %{language: "AR-ae"},
        tenant: site.id,
        authorize?: false,
        context: %{page_code: :package}
      )
      |> Ash.update!()

    assert updated.language == "ar-AE"
  end

  test "a translation's address names the language in lower case" do
    page = %{path: "/about", language: "en"}

    assert PageEditions.translation_path(page, "pt-BR") == "/pt-br/about"
    assert PageEditions.translation_path(page, "zh-Hant") == "/zh-hant/about"

    assert PageEditions.translation_path(%{path: "/pt-br/about", language: "pt-BR"}, "en") ==
             "/en/about"

    assert PageEditions.translation_path(%{path: "/:lang/about", language: "en"}, "pt-BR") ==
             "/pt-br/about"
  end
end
