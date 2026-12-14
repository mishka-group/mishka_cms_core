# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SiteLanguagesAndWidgetsTest do
  @moduledoc """
  A site's languages and a person's dashboard widget settings as `MishkaCmsCore.Runtime.SiteSetting`
  actions, the ones an agent runs. A site admin reads and sets their own site's languages and is
  refused another site's and the master twins, a user under no dashboard permission is refused, and
  a master runs the twins on any site. Widget settings are always the actor's own: only a widget
  the actor may see is listed or written, and a save is checked whole before anything is written.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Dashboard.Widget
  alias MishkaCmsCore.Dashboard.Widgets.RecentActivity
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @widget "recent-activity"
  @activity "admin:dashboard:runtime:activity"

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()
    :ok = MishkaCmsCore.Test.Installer.await([RecentActivity])

    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      master: create_user_with_permissions!(["admin:dashboard:setting", @activity]),
      admin:
        create_user_with_permissions!(["admin:dashboard:setting", @activity], site_id: site.id),
      other_admin:
        create_user_with_permissions!(["admin:dashboard:setting", @activity], site_id: other.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id),
      nobody: create_user_with_permissions!([], site_id: site.id)
    }
  end

  describe "a site's languages" do
    test "a site admin reads their own site's, each named, with the master's bounds", ctx do
      {:ok, _} = Settings.put("site.languages", ["en", "ar"], site_id: ctx.site.id)

      assert {:ok, answer} = Runtime.site_languages(actor: ctx.admin, tenant: ctx.site.id)

      assert [%{code: "en", direction: "ltr"}, %{code: "ar", direction: "rtl", name: name}] =
               answer.languages

      assert name == Languages.name("ar")
      assert answer.url_mode in Languages.url_modes()
      assert answer.site_id == ctx.site.id
    end

    test "a site admin sets their own site's, as a save of those settings", ctx do
      assert {:ok, %{saved: saved}} =
               Runtime.put_site_languages(["fr", "en"], %{url_mode: :prefix_all},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Enum.sort(saved) == ["site.language_urls", "site.languages"]
      assert Languages.site(ctx.site.id) == ["fr", "en"]
      assert Languages.url_mode(ctx.site.id) == "prefix_all"
    end

    test "a code that is not a language refuses the save and writes nothing", ctx do
      before = Languages.site(ctx.site.id)

      assert {:error, %Ash.Error.Invalid{errors: [%{path: ["site.languages"]}]}} =
               Runtime.put_site_languages(["en", "English"],
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Languages.site(ctx.site.id) == before
    end

    test "another site's admin, a user under no permission and a site admin on a twin are refused",
         ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.site_languages(actor: ctx.other_admin, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.put_site_languages(["en"], actor: ctx.other_admin, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.site_languages(actor: ctx.nobody, tenant: ctx.site.id)

      assert {:error, _refused} =
               Runtime.put_site_languages(["en"], actor: ctx.page_admin, tenant: ctx.site.id)

      assert {:error, _refused} = Runtime.master_site_languages(ctx.other.id, actor: ctx.admin)

      assert {:error, _refused} =
               Runtime.master_put_site_languages(ctx.other.id, ["en"], actor: ctx.admin)

      assert Languages.site(ctx.other.id) == Languages.site(nil)
    end

    test "a master reads and sets any site's with the twins", ctx do
      assert {:ok, %{saved: ["site.languages"]}} =
               Runtime.master_put_site_languages(ctx.other.id, ["de", "en"], actor: ctx.master)

      assert {:ok, %{languages: [%{code: "de"}, %{code: "en"}], site_id: site_id}} =
               Runtime.master_site_languages(ctx.other.id, actor: ctx.master)

      assert site_id == ctx.other.id
    end
  end

  describe "widget settings" do
    defp listed(answer), do: Enum.find(answer, &(&1.widget == @widget))

    test "a site admin reads and saves their own, which nobody else sees", ctx do
      assert {:ok, answer} = Runtime.widget_settings(actor: ctx.admin, tenant: ctx.site.id)
      assert %{settings: [%{key: "count", type: :integer, min: 3, max: 20}]} = listed(answer)

      assert {:ok, %{saved: ["count"]}} =
               Runtime.put_widget_settings(@widget, %{"count" => "9"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Widget.config(widget!(ctx.admin), ctx.admin)["count"] == 9
      assert Widget.config(widget!(ctx.other_admin), ctx.other_admin)["count"] == 6

      assert {:ok, answer} = Runtime.widget_settings(actor: ctx.admin, tenant: ctx.site.id)
      assert %{settings: [%{value: 9}]} = listed(answer)
    end

    test "a save holding an undeclared key or a value off its bounds writes nothing", ctx do
      assert {:error, %Ash.Error.Invalid{errors: [%{path: ["size"]}]}} =
               Runtime.put_widget_settings(@widget, %{"count" => "9", "size" => "1"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.put_widget_settings(@widget, %{"count" => "x"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert Widget.config(widget!(ctx.admin), ctx.admin)["count"] == 6
    end

    test "a widget the actor may not see is neither listed nor written", ctx do
      assert {:ok, answer} = Runtime.widget_settings(actor: ctx.page_admin, tenant: ctx.site.id)
      refute listed(answer)

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :widget}]}} =
               Runtime.put_widget_settings(@widget, %{"count" => "9"},
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )
    end

    test "another site, no permission and a site admin on a twin are refused", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.widget_settings(actor: ctx.other_admin, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.widget_settings(actor: ctx.nobody, tenant: ctx.site.id)

      assert {:error, _refused} = Runtime.master_widget_settings(actor: ctx.admin)

      assert {:error, _refused} =
               Runtime.master_put_widget_settings(@widget, %{"count" => "9"}, actor: ctx.admin)

      assert Widget.config(widget!(ctx.admin), ctx.admin)["count"] == 6
    end

    test "a master reads and saves their own with the twins", ctx do
      assert {:ok, %{saved: ["count"]}} =
               Runtime.master_put_widget_settings(@widget, %{"count" => 12}, actor: ctx.master)

      assert {:ok, answer} = Runtime.master_widget_settings(actor: ctx.master)
      assert %{settings: [%{value: 12}]} = listed(answer)
    end
  end

  defp widget!(user), do: user |> Widget.collect() |> Enum.find(&(&1.id == @widget))
end
