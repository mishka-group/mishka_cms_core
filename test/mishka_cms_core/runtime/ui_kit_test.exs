# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.UiKitTest do
  @moduledoc """
  A site's UI kit as `MishkaCmsCore.Runtime.UiKit` actions, the ones an agent runs. A kit is named,
  never a path; a site admin who writes components compares and upgrades their own site, another
  site's admin and a user without components are refused, and a master runs the twins on any site.

  The kits directory is pointed at a folder holding one small kit at `2.0.0`, and each site starts
  with its `1.0.0` rows, so nothing depends on a shipped kit's version. `async: false`: the
  directory is the node's, and installs rebuild the site's modules.
  """
  use MishkaCmsCore.DataCase, async: false

  require Ash.Query

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.Handlers.UiKitHandler
  alias MishkaCmsCore.Runtime.UiKit

  @moduletag :integration

  setup do
    dir = Path.join(System.tmp_dir!(), "ui_kit_#{System.unique_integer([:positive])}")
    old_dir = Path.join(dir, "old")
    File.mkdir_p!(old_dir)

    kits_dir = Application.get_env(:mishka_cms_core, :ui_kits_dir)
    Application.put_env(:mishka_cms_core, :ui_kits_dir, dir)

    on_exit(fn ->
      Application.put_env(:mishka_cms_core, :ui_kits_dir, kits_dir)
      File.rm_rf(dir)
    end)

    old = write_bundle!(old_dir, "1.0.0")
    write_bundle!(dir, "2.0.0")

    site = create_site!()
    other = create_site!()
    UiKitHandler.install_kit!(old, site_id: site.id)
    UiKitHandler.install_kit!(old, site_id: other.id)

    %{
      site: site,
      other: other,
      master: create_user_with_permissions!(["admin:dashboard:runtime:component"]),
      admin:
        create_user_with_permissions!(["admin:dashboard:runtime:component"], site_id: site.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  defp write_bundle!(dir, version) do
    path = Path.join(dir, "kitaction.json")

    bundle = %{
      "$schema" => "mishka.ui_kit.bundle.v3",
      "name" => "kitaction",
      "version" => version,
      "components" => [
        %{"name" => "kact-card", "type" => "widgets", "template" => "<span>#{version}</span>\n"},
        %{"name" => "kact-note", "type" => "widgets", "template" => "<p>note</p>\n"}
      ]
    }

    File.write!(path, Jason.encode!(bundle))
    path
  end

  defp standing(%{components: components}, name),
    do: Enum.find_value(components, &(&1.name == name and &1.standing))

  test "lists the kits by name, opening none", ctx do
    assert {:ok, kits} = Runtime.ui_kits(actor: ctx.admin, tenant: ctx.site.id)
    assert %{kit: "kitaction", app: nil} in kits
    refute Enum.any?(kits, &Map.has_key?(&1, :path))
  end

  describe ":plan" do
    test "a site admin sees their own site's components against the kit, writing nothing", ctx do
      assert {:ok, plan} = Runtime.plan_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.site.id)

      assert %{kit: "kitaction", version: "2.0.0"} = plan
      assert plan.site_id == ctx.site.id
      assert standing(plan, "kact-card") == :outdated
      assert standing(plan, "kact-note") == :outdated
      assert Enum.all?(plan.components, &is_binary(&1.note))
    end

    test "is refused to another site's admin, a user without components, and a site admin's twin",
         ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.plan_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.plan_ui_kit("kitaction", actor: ctx.page_admin, tenant: ctx.site.id)

      assert {:error, _refused} =
               Runtime.master_plan_ui_kit(ctx.other.id, "kitaction", actor: ctx.admin)
    end

    test "refuses a kit that is not there, and a path in place of a name", ctx do
      for kit <- ["nope", "../kitaction", Path.join(System.tmp_dir!(), "kitaction")] do
        assert {:error, %Ash.Error.Invalid{errors: [%{field: :kit}]}} =
                 Runtime.plan_ui_kit(kit, actor: ctx.admin, tenant: ctx.site.id)
      end

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :kit}]}} =
               Runtime.plan_ui_kit("kitaction", %{app: "no_such_app"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end

  describe ":upgrade" do
    test "a site admin takes the newer components on their own site, leaving the other site's",
         ctx do
      assert {:ok, %{updated: ["kact-card", "kact-note"], message: message} = report} =
               Runtime.upgrade_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.site.id)

      assert report.site_id == ctx.site.id
      assert message =~ "Updated 2 components"

      {:ok, plan} = Runtime.plan_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.site.id)
      assert standing(plan, "kact-card") == :current

      {:ok, theirs} = Runtime.master_plan_ui_kit(ctx.other.id, "kitaction", actor: ctx.master)
      assert standing(theirs, "kact-card") == :outdated

      assert {:ok, %{updated: []}} =
               Runtime.upgrade_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.site.id)
    end

    test "is refused to another site's admin and a user without components, writing nothing",
         ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.upgrade_ui_kit("kitaction", actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.upgrade_ui_kit("kitaction", actor: ctx.page_admin, tenant: ctx.site.id)

      {:ok, plan} = Runtime.master_plan_ui_kit(ctx.other.id, "kitaction", actor: ctx.master)
      assert standing(plan, "kact-card") == :outdated
    end

    test "a master upgrades any site with the twin", ctx do
      assert {:ok, %{updated: ["kact-card", "kact-note"]}} =
               Runtime.master_upgrade_ui_kit(ctx.other.id, "kitaction", actor: ctx.master)
    end
  end

  describe ":install" do
    setup do
      bundle = %{
        "$schema" => "mishka.ui_kit.bundle.v3",
        "name" => "kitextra",
        "version" => "1.0.0",
        "components" => [
          %{
            "name" => "kext-badge",
            "type" => "widgets",
            "template" => "<b>badge</b>\n",
            "dependencies" => ["kext-dot"]
          },
          %{"name" => "kext-dot", "type" => "widgets", "template" => "<i>dot</i>\n"},
          %{"name" => "kext-other", "type" => "widgets", "template" => "<s>other</s>\n"}
        ]
      }

      :mishka_cms_core
      |> Application.get_env(:ui_kits_dir)
      |> Path.join("kitextra.json")
      |> File.write!(Jason.encode!(bundle))

      :ok
    end

    defp names(site_id) do
      MishkaCmsCore.Runtime.Component
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> Ash.Query.filter(site_id == ^site_id and like(name, "kext-%"))
      |> Ash.read!(authorize?: false, page: [limit: 50])
      |> Map.fetch!(:results)
      |> Enum.map(& &1.name)
      |> Enum.sort()
    end

    test "a site admin installs a component with the ones it needs on their own site", ctx do
      site_id = ctx.site.id

      assert {:ok, %{site_id: ^site_id, installed: ["kext-badge", "kext-dot"]}} =
               UiKit
               |> Ash.ActionInput.for_action(:install, %{components: ["kext-badge"]},
                 actor: ctx.admin,
                 tenant: site_id
               )
               |> Ash.run_action()

      assert names(site_id) == ["kext-badge", "kext-dot"]
      assert names(ctx.other.id) == []
    end

    test "refuses a name no kit has, another site, and a user without components", ctx do
      install = fn components, opts ->
        UiKit
        |> Ash.ActionInput.for_action(:install, %{components: components}, opts)
        |> Ash.run_action()
      end

      assert {:error, %Ash.Error.Invalid{}} =
               install.(["kext-none"], actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               install.(["kext-dot"], actor: ctx.admin, tenant: ctx.other.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               install.(["kext-dot"], actor: ctx.page_admin, tenant: ctx.site.id)

      assert names(ctx.site.id) == []
      assert names(ctx.other.id) == []
    end

    test "a master installs on any site with the twin", ctx do
      assert {:ok, %{installed: ["kext-other"]}} =
               UiKit
               |> Ash.ActionInput.for_action(
                 :master_install,
                 %{site_id: ctx.other.id, components: ["kext-other"]},
                 actor: ctx.master
               )
               |> Ash.run_action()

      assert names(ctx.other.id) == ["kext-other"]
    end

    test "a master installs among the global components with the twin and no site_id", ctx do
      assert {:ok, %{site_id: nil, installed: ["kext-badge", "kext-dot"]}} =
               UiKit
               |> Ash.ActionInput.for_action(:master_install, %{components: ["kext-badge"]},
                 actor: ctx.master
               )
               |> Ash.run_action()

      global =
        MishkaCmsCore.Runtime.Component
        |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
        |> Ash.Query.filter(is_nil(site_id) and like(name, "kext-%"))
        |> Ash.read!(authorize?: false, page: [limit: 50])
        |> Map.fetch!(:results)
        |> Enum.map(& &1.name)
        |> Enum.sort()

      assert global == ["kext-badge", "kext-dot"]
      assert names(ctx.site.id) == []
    end

    test "a site admin is refused the twin", ctx do
      assert {:error, _refused} =
               UiKit
               |> Ash.ActionInput.for_action(:master_install, %{components: ["kext-dot"]},
                 actor: ctx.admin
               )
               |> Ash.run_action()
    end

    test "an agent is served it with its master twin" do
      maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

      assert %{master_action: :master_install, rule: nil} = maps["runtime:ui_kit:install"]
    end
  end
end
