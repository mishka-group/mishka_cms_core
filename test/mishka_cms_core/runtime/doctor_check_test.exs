# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.DoctorCheckTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.DoctorCheck`, an extension's "check and repair" window as actions the
  window and an agent both run: a site admin runs the checks of an area they hold on their own site
  and repairs one, a check of another area is neither shown nor repaired, another site is refused,
  a master runs the twins on any site, and an unknown extension is refused.

  The checks come from `MishkaCmsCore.Test.Plugins.DoctorChecksProbe` on `:mishka_kit_host`, made
  an extension there is to install by a probe on `installer:extension:install`.
  """
  use MishkaCmsCore.DataCase, async: false

  @moduletag :capture_log

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Install.{DoctorChecks, Extensions}
  alias MishkaCmsCore.Runtime.DoctorCheck
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCore.Test.Plugins.{AgentExtensionProbe, DoctorChecksProbe}

  @area "admin:dashboard:kit_host:product"

  setup do
    Installer.register!(DoctorChecksProbe, DoctorChecks.event())

    Installer.register!(AgentExtensionProbe, Extensions.event(), %{extension: :mishka_kit_host})

    on_exit(&DoctorChecksProbe.reset/0)

    test = self()

    DoctorChecksProbe.answer(fn _data ->
      [
        %{
          id: "prices",
          label: "Prices",
          permission: @area,
          group: "Test extension",
          group_id: "kit_host",
          run: fn _site_id, _actor ->
            {:problems, [%{id: "p1", text: "One price is missing.", repair: "Make it"}]}
          end,
          repair: %{
            label: "Check every price",
            run: fn site_id, _actor, problem ->
              send(test, {:repaired, site_id, problem && problem.id})
              {:ok, "Repaired."}
            end
          }
        },
        %{
          id: "orders",
          label: "Orders",
          permission: "admin:dashboard:kit_host:order",
          group: "Test extension",
          group_id: "kit_host",
          run: fn _site_id, _actor -> :ok end
        }
      ]
    end)

    site = create_site!()

    %{
      site: site,
      other: create_site!(),
      admin: create_user_with_permissions!([@area], site_id: site.id),
      master: create_user_with_permissions!([@area])
    }
  end

  defp run(action, arguments, opts) do
    DoctorCheck
    |> Ash.ActionInput.for_action(action, arguments, opts)
    |> Ash.run_action()
  end

  test "a site admin runs the checks of an area they hold, with what each found", ctx do
    assert {:ok, %{checks: [check]}} =
             run(:checks, %{app: "mishka_kit_host"}, actor: ctx.admin, tenant: ctx.site.id)

    assert %{key: "kit_host:prices", outcome: :problems, repair: "Check every price"} = check
    assert [%{id: "p1", repair: "Make it"}] = check.problems
  end

  test "a site admin repairs a whole check or one problem, and not a check they do not see",
       ctx do
    site_id = ctx.site.id
    opts = [actor: ctx.admin, tenant: site_id]

    assert {:ok, %{status: :ok, message: "Repaired."}} =
             run(:repair, %{app: "mishka_kit_host", key: "kit_host:prices"}, opts)

    assert_received {:repaired, ^site_id, nil}

    assert {:ok, _repaired} =
             run(
               :repair,
               %{app: "mishka_kit_host", key: "kit_host:prices", problem_id: "p1"},
               opts
             )

    assert_received {:repaired, ^site_id, "p1"}

    assert {:error, %Ash.Error.Invalid{}} =
             run(:repair, %{app: "mishka_kit_host", key: "kit_host:orders"}, opts)
  end

  test "another site and an unknown extension are refused", ctx do
    assert {:error, _not_theirs} =
             run(:checks, %{app: "mishka_kit_host"}, actor: ctx.admin, tenant: ctx.other.id)

    assert {:error, %Ash.Error.Invalid{}} =
             run(:checks, %{app: "no_such_app"}, actor: ctx.admin, tenant: ctx.site.id)

    assert {:error, _master_only} =
             run(:master_checks, %{site_id: ctx.site.id, app: "mishka_kit_host"},
               actor: ctx.admin
             )
  end

  test "a master runs and repairs on any site with the twins", ctx do
    other_id = ctx.other.id

    assert {:ok, %{site_id: ^other_id, checks: [_prices]}} =
             run(:master_checks, %{site_id: other_id, app: "mishka_kit_host"}, actor: ctx.master)

    assert {:ok, _repaired} =
             run(
               :master_repair,
               %{site_id: other_id, app: "mishka_kit_host", key: "kit_host:prices"},
               actor: ctx.master
             )

    assert_received {:repaired, ^other_id, nil}
  end

  test "an agent is served the checks as a read and the repair, with their master twins" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{type: :read, open_to: :staff, master_action: :master_checks} =
             maps["runtime:doctor_check:checks"]

    assert %{open_to: :staff, master_action: :master_repair, rule: nil} =
             maps["runtime:doctor_check:repair"]
  end
end
