# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.ComponentDuplicateActionTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.Component`'s `:duplicate` and its master twin, the inspector's Duplicate
  as an action an agent runs (`MishkaCmsCore.Runtime.ComponentCopy` does the copy): a component
  writer copies their own site's row, is refused another site's, a shared one and without the
  right to write components, and a master copies any row into its own scope.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Runtime.Component

  @moduletag :integration
  @moduletag :capture_log

  setup do
    site = create_site!()
    other = create_site!()

    %{
      site: site,
      mine: create_component!(site_id: site.id),
      theirs: create_component!(site_id: other.id),
      shared: create_component!(),
      admin:
        create_user_with_permissions!(["admin:dashboard:runtime:component"], site_id: site.id),
      reader: create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:runtime:component"])
    }
  end

  defp run(action, id, opts) do
    Component
    |> Ash.ActionInput.for_action(action, %{component_id: id}, opts)
    |> Ash.run_action()
  end

  test "a component writer copies their own site's component", ctx do
    assert {:ok, %Component{} = copy} =
             run(:duplicate, ctx.mine.id, actor: ctx.admin, tenant: ctx.site.id)

    assert copy.site_id == ctx.site.id
    assert copy.name =~ ~r/-copy-[a-z2-7]{4}$/
    assert copy.id != ctx.mine.id
  end

  test "another site's, a shared one and a user without components are refused", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    assert {:error, _not_found} = run(:duplicate, ctx.theirs.id, opts)
    assert {:error, %Ash.Error.Invalid{}} = run(:duplicate, ctx.shared.id, opts)

    assert {:error, %Ash.Error.Forbidden{}} =
             run(:duplicate, ctx.mine.id, actor: ctx.reader, tenant: ctx.site.id)
  end

  test "a master copies a site's row into that site and a shared one into a shared copy", ctx do
    assert {:ok, %{site_id: site_id}} = run(:master_duplicate, ctx.theirs.id, actor: ctx.master)
    assert site_id == ctx.theirs.site_id
    assert {:ok, %{site_id: nil}} = run(:master_duplicate, ctx.shared.id, actor: ctx.master)
  end

  test "an agent is served it with its master twin" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{master_action: :master_duplicate, rule: nil} =
             maps["runtime:component:duplicate"]
  end
end
