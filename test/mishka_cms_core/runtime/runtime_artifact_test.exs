# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.RuntimeArtifactTest do
  @moduledoc """
  A runtime record's status and its Compile now as `MishkaCmsCore.Runtime.RuntimeArtifact` actions,
  the ones the preview and an agent both run. A site admin who writes the type reaches their own
  site's records, a site admin of another site and a user without the type are refused, and a
  master runs the twin on any site's record.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.Compilers.Helpers
  alias MishkaCmsCore.Runtime.Compilers.ModuleCompiler

  setup do
    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      master: create_user_with_permissions!(["admin:dashboard:runtime:component"]),
      admin:
        create_user_with_permissions!(["admin:dashboard:runtime:component"], site_id: site.id),
      stranger:
        create_user_with_permissions!(["admin:dashboard:runtime:component"], site_id: other.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  defp lazy_component!(site) do
    component =
      create_component!(
        site_id: site.id,
        name: "artifact-#{System.unique_integer([:positive])}",
        template: ~s(<b>built</b>),
        precompile: false
      )

    module = Helpers.module_name(component.name, site.name, "Component")
    on_exit(fn -> ModuleCompiler.unload(module) end)
    {component, module}
  end

  describe ":status" do
    test "a site admin who writes the type reads their own record's status", ctx do
      {component, module} = lazy_component!(ctx.site)

      assert {:ok, status} =
               Runtime.runtime_status(:component, component.id,
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert %{source: :component, state: :lazy_ready, active: true, artifact_loaded: false} =
               status

      assert status.module == inspect(module)
      assert status.site_name == ctx.site.name
    end

    test "is refused to another site's admin, a user without the type, and a site admin's twin",
         ctx do
      {component, _module} = lazy_component!(ctx.site)

      assert {:error, _not_theirs} =
               Runtime.runtime_status(:component, component.id,
                 actor: ctx.stranger,
                 tenant: ctx.other.id
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.runtime_status(:component, component.id,
                 actor: ctx.stranger,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.runtime_status(:component, component.id,
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.master_runtime_status(:component, component.id, actor: ctx.admin)
    end

    test "a master reads any site's record with the twin", ctx do
      {component, _module} = lazy_component!(ctx.other)

      assert {:ok, %{id: id, site_name: site_name}} =
               Runtime.master_runtime_status(:component, component.id, actor: ctx.master)

      assert id == component.id
      assert site_name == ctx.other.name
    end

    test "refuses a source that is not a runtime type", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.runtime_status(:setting, Ecto.UUID.generate(),
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end

  describe ":compile" do
    test "a site admin builds their own lazy component now, and the status says it is loaded",
         ctx do
      {component, module} = lazy_component!(ctx.site)
      refute Helpers.loaded?(module)

      assert {:ok, %{module: name, status: status}} =
               Runtime.compile_runtime_record(:component, component.id,
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert name == inspect(module)
      assert Helpers.loaded?(module)
      assert status.artifact_loaded
    end

    test "is refused to another site's admin and a user without the type, building nothing",
         ctx do
      {component, module} = lazy_component!(ctx.site)

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.compile_runtime_record(:component, component.id,
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )

      assert {:error, _not_theirs} =
               Runtime.compile_runtime_record(:component, component.id,
                 actor: ctx.stranger,
                 tenant: ctx.other.id
               )

      assert {:error, %Ash.Error.Invalid{}} =
               Runtime.master_compile_runtime_record(:component, component.id, actor: ctx.admin)

      refute Helpers.loaded?(module)
    end

    test "a master builds any site's component with the twin", ctx do
      {component, module} = lazy_component!(ctx.other)

      assert {:ok, _compiled} =
               Runtime.master_compile_runtime_record(:component, component.id, actor: ctx.master)

      assert Helpers.loaded?(module)
    end

    test "an inactive record has nothing to compile", ctx do
      component =
        create_component!(
          site_id: ctx.site.id,
          name: "artifact-off-#{System.unique_integer([:positive])}",
          active: false
        )

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :id}]}} =
               Runtime.compile_runtime_record(:component, component.id,
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end
end
