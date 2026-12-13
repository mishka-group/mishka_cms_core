# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.TranslationActionsTest do
  @moduledoc """
  The translation page's word-wide work as `MishkaCmsCore.Runtime.Translation` actions, the ones the
  page and an agent both run: `:sync`, `:purge_unused` and `:add_language`, and their `master_`
  twins. A site admin works on their own site, is refused on another, a user without the
  translation section is refused, and a master runs the twin on any site.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.{Translation, Translations}

  require Ash.Query

  @moduletag :integration

  defp unique(label), do: "#{label} #{System.unique_integer([:positive])}"

  defp rows(keys) do
    Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(key in ^keys)
    |> Ash.read!(authorize?: false, page: false)
  end

  defp unregister!(keys) do
    %Ash.BulkResult{status: :success} =
      keys
      |> rows()
      |> Ash.bulk_destroy(:master_destroy, %{}, authorize?: false, strategy: [:stream])

    assert rows(keys) == []
  end

  defp template(keys), do: Enum.map_join(keys, &~s|<p>{t("#{&1}")}</p>|)

  setup do
    site = create_site_in!(["en", "he"])
    other = create_site_in!(["en", "he"])
    [asked, theirs, gone] = [unique("Asked"), unique("Theirs"), unique("Gone")]

    create_component!(site_id: site.id, template: template([asked]))
    create_component!(site_id: other.id, template: template([theirs]))
    :ok = Translations.register(site.id, [gone])
    :ok = Translations.register(other.id, [gone])
    unregister!([asked, theirs])

    %{
      site: site,
      other: other,
      asked: asked,
      theirs: theirs,
      gone: gone,
      master: create_user_with_permissions!(["admin:dashboard:runtime:translation"]),
      admin:
        create_user_with_permissions!(["admin:dashboard:runtime:translation"], site_id: site.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  describe ":sync" do
    test "a site admin scans their own site's templates", %{admin: admin, site: site} = ctx do
      site_id = site.id

      assert {:ok, %{site_id: ^site_id, all: false}} =
               Runtime.sync_translations(actor: admin, tenant: site.id)

      assert ctx.asked |> List.wrap() |> rows() |> Enum.map(& &1.language) |> Enum.sort() ==
               ["en", "he"]

      assert rows([ctx.theirs]) == []
    end

    test "a site admin is refused another site, and so is a user without the section", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.sync_translations(actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.sync_translations(actor: ctx.page_admin, tenant: ctx.site.id)

      assert rows([ctx.asked, ctx.theirs]) == []
    end

    test "a site admin cannot run the master's twin", ctx do
      assert {:error, _refused} =
               Runtime.master_sync_translations(%{site_id: ctx.other.id}, actor: ctx.admin)

      assert rows([ctx.theirs]) == []
    end

    test "a master scans any one site with the twin, and every site with all", ctx do
      other_id = ctx.other.id

      assert {:ok, %{site_id: ^other_id, all: false}} =
               Runtime.master_sync_translations(%{site_id: other_id}, actor: ctx.master)

      assert length(rows([ctx.theirs])) == 2
      assert rows([ctx.asked]) == []

      assert {:ok, %{all: true}} =
               Runtime.master_sync_translations(%{all: true}, actor: ctx.master)

      assert length(rows([ctx.asked])) == 2
    end
  end

  describe ":purge_unused" do
    test "a dry run lists the site's unused rows and removes nothing", %{admin: admin} = ctx do
      ids = ctx.gone |> List.wrap() |> rows() |> Enum.filter(&(&1.site_id == ctx.site.id))

      assert {:ok, %{removed: 0, unused_ids: listed}} =
               Runtime.purge_unused_translations(%{dry_run: true},
                 actor: admin,
                 tenant: ctx.site.id
               )

      assert MapSet.new(listed) == MapSet.new(ids, & &1.id)
      assert length(rows([ctx.gone])) == 4
    end

    test "a site admin removes their own site's unused rows, never another site's", ctx do
      assert {:ok, %{removed: 2}} =
               Runtime.purge_unused_translations(actor: ctx.admin, tenant: ctx.site.id)

      assert ctx.gone |> List.wrap() |> rows() |> Enum.map(& &1.site_id) |> Enum.uniq() ==
               [ctx.other.id]
    end

    test "is refused on another site and to a user without the section", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.purge_unused_translations(actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.purge_unused_translations(actor: ctx.page_admin, tenant: ctx.site.id)

      assert length(rows([ctx.gone])) == 4
    end

    test "a master removes any site's with the twin", ctx do
      assert {:ok, %{removed: 2}} =
               Runtime.master_purge_unused_translations(%{site_id: ctx.other.id},
                 actor: ctx.master
               )

      assert ctx.gone |> List.wrap() |> rows() |> Enum.map(& &1.site_id) |> Enum.uniq() ==
               [ctx.site.id]
    end
  end

  describe ":add_language" do
    test "a site admin gives their own site's word a language it publishes", ctx do
      unregister!([ctx.gone])

      assert {:ok, %{language: "he", site_id: site_id}} =
               Runtime.add_translation_language(ctx.gone, "he",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert site_id == ctx.site.id
      assert %{site_id: ^site_id} = Enum.find(rows([ctx.gone]), &(&1.language == "he"))
    end

    test "is refused on another site, to a user without the section, and for no language", ctx do
      unregister!([ctx.gone])

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.add_translation_language(ctx.gone, "he",
                 actor: ctx.admin,
                 tenant: ctx.other.id
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.add_translation_language(ctx.gone, "he",
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.add_translation_language(ctx.gone, "not a language!",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert rows([ctx.gone]) == []
    end

    test "a master adds to any site's word with the twin", ctx do
      unregister!([ctx.gone])

      assert {:ok, %{site_id: site_id}} =
               Runtime.master_add_translation_language(ctx.other.id, ctx.gone, "en",
                 actor: ctx.master
               )

      assert site_id == ctx.other.id

      assert ctx.gone |> List.wrap() |> rows() |> Enum.map(& &1.site_id) |> Enum.uniq() == [
               site_id
             ]
    end
  end
end
