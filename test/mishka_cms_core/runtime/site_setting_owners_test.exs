# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SiteSettingOwnersTest do
  @moduledoc """
  The `"settings:save:check"` event of `MishkaCmsCore.Runtime.SiteSetting`'s saves: an extension
  refuses a key it owns, or takes its write over, for a site admin, a master and an agent alike,
  and the core writes every other key as before. While the event's plugins cannot run, nothing is
  saved.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.Resources.Actions.SiteSettings
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Plugins.SettingOwnerPlugin
  alias MishkaInstaller.Event.{Event, EventHandler}

  @event "settings:save:check"

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()

    {:ok, _} =
      Event.write(%{
        name: SettingOwnerPlugin,
        event: @event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile(@event, :start, false)

    on_exit(fn ->
      Event.unregister(:name, SettingOwnerPlugin, false)
      EventHandler.do_compile(@event, :start, false)
    end)

    site = create_site!()

    %{
      site: site,
      master: create_user_with_permissions!(["admin:dashboard:setting"]),
      admin: create_user_with_permissions!(["admin:dashboard:setting"], site_id: site.id)
    }
  end

  test "the event is the one the actions name" do
    assert SiteSettings.save_check_event() == @event
  end

  test "an owned key the owner refuses refuses the whole save, a site admin's and a master's",
       ctx do
    values = %{"site.tagline" => "refused", "site.title" => "Acme"}

    assert {:error, %Ash.Error.Invalid{errors: [error]}} =
             Runtime.put_site_settings(values, actor: ctx.admin, tenant: ctx.site.id)

    assert error.path == ["site.tagline"] and error.message =~ "tagline page"

    assert {:error, %Ash.Error.Invalid{}} =
             Runtime.master_put_site_settings(ctx.site.id, values, actor: ctx.master)

    refute Settings.get_own("site.title", nil, ctx.site.id) == "Acme"
    assert Settings.get_own("site.tagline", nil, ctx.site.id) == nil
  end

  test "an owned key is written by its owner, and the rest by the core", ctx do
    values = %{"site.tagline" => "Fresh", "site.title" => "Acme"}

    assert {:ok, %{saved: saved}} =
             Runtime.put_site_settings(values, actor: ctx.admin, tenant: ctx.site.id)

    assert Enum.sort(saved) == ["site.tagline", "site.title"]
    site_id = ctx.site.id

    assert_received {:routed, "site.tagline", "Fresh",
                     %{step: :put, site_id: ^site_id, agent: false}}

    assert Settings.get_own("site.tagline", nil, site_id) == "Fresh (by its owner)"
    assert Settings.get_own("site.title", nil, site_id) == "Acme"
  end

  test "an agent's save is asked about as an agent's, and a master's reset as a reset", ctx do
    site_id = ctx.site.id

    assert {:ok, _saved} =
             MishkaCmsCore.Runtime.SiteSetting
             |> Ash.ActionInput.for_action(:put, %{values: %{"site.tagline" => "Agent"}},
               actor: ctx.admin,
               tenant: site_id,
               context: %{shared: %{hub: true}}
             )
             |> Ash.run_action()

    assert_received {:routed, "site.tagline", "Agent", %{agent: true}}

    assert {:ok, %{saved: ["site.tagline"]}} =
             Runtime.master_reset_site_settings(site_id, ["site.tagline"], actor: ctx.master)

    assert_received {:routed, "site.tagline", _default, %{step: :reset, site_id: ^site_id}}
  end

  test "a key left as it was is not asked about", ctx do
    {:ok, _} = Settings.put("site.tagline", "refused", site_id: ctx.site.id)

    assert {:ok, %{unchanged: ["site.tagline"]}} =
             Runtime.put_site_settings(%{"site.tagline" => "refused"},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "while the event's plugins cannot run, nothing is saved", ctx do
    MishkaCmsCore.Test.EventCannotRun.stub!(@event)

    assert {:error, %Ash.Error.Invalid{errors: [error]}} =
             Runtime.put_site_settings(%{"site.title" => "Acme"},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert error.path == ["site.title"]
    refute Settings.get_own("site.title", nil, ctx.site.id) == "Acme"
  end
end
