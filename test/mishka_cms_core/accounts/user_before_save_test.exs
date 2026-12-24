# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.UserBeforeSaveTest do
  @moduledoc """
  `cms_core:user:before_save`: an extension hears every admin create and update of an account before
  it is saved, a site admin's and a master's, and may refuse it with a sentence for a field. With no
  plugin the write is as it was, and while the plugins cannot run it is refused.

  `async: false`: the compiled event is the node's.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook
  alias MishkaCmsCore.Test.EventCannotRun
  alias MishkaCmsCore.Test.Plugins.AccountSaveGate
  alias MishkaInstaller.Event.{Event, EventHandler}

  @event "cms_core:user:before_save"
  @password "Password123!"
  @refusal "This account never signs in with a password."

  setup do
    site = create_site!()

    %{
      site: site,
      admin: create_user_with_permissions!(["admin:dashboard:user"], site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:user"]),
      keyless: create_user!(site_id: site.id, email: unique_email("keyless"))
    }
  end

  defp gate(_ctx) do
    Process.register(self(), :__plugin_hook_probe__)

    {:ok, _} =
      Event.write(%{
        name: AccountSaveGate,
        event: @event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile(@event, :start, false)

    on_exit(fn ->
      Event.unregister(:name, AccountSaveGate, false)
      EventHandler.do_compile(@event, :start, false)
    end)
  end

  defp create(action, params, opts),
    do: User |> Ash.Changeset.for_create(action, params, opts) |> Ash.create()

  defp update(user, action, params, opts),
    do: user |> Ash.Changeset.for_update(action, params, opts) |> Ash.update()

  defp master_update(user, params, master) do
    User
    |> Ash.ActionInput.for_action(:master_update, Map.put(params, :id, user.id), actor: master)
    |> Ash.run_action()
  end

  defp passwords, do: %{password: @password, password_confirmation: @password}

  # One write through each admin action, the account's address being `email`.
  defp writes(%{site: site, admin: admin, master: master, keyless: user}) do
    tenant = [actor: admin, tenant: site.id]
    global = [actor: master]
    new = &Map.put(&1, :email, unique_email("keyless"))
    # As the Users page of a master reads it, on no site.
    seen = Ash.get!(User, user.id, action: :master_read, actor: master)

    [
      tenant_create: fn -> create(:tenant_create, new.(passwords()), tenant) end,
      master_create: fn ->
        create(:master_create, new.(Map.put(passwords(), :site_id, site.id)), global)
      end,
      tenant_update: fn -> update(user, :tenant_update, passwords(), tenant) end,
      master_form_update: fn -> update(seen, :master_form_update, passwords(), global) end,
      update: fn -> master_update(user, passwords(), master) end
    ]
  end

  describe "with a plugin that refuses a password" do
    setup :gate

    test "every admin write that sets one is refused at its field, and nothing is saved", ctx do
      accounts = Ash.count!(User, authorize?: false)

      for {action, write} <- writes(ctx) do
        assert {:error, %Ash.Error.Invalid{errors: errors}} = write.(), "#{action}"
        assert_received {:account_before_save, ^action, _meta}

        assert Enum.any?(errors, &match?(%{field: :password, message: @refusal}, &1)),
               "#{action}: #{inspect(errors)}"
      end

      assert Ash.count!(User, authorize?: false) == accounts

      stored = Ash.get!(User, ctx.keyless.id, authorize?: false)
      assert stored.hashed_password == ctx.keyless.hashed_password
    end

    test "an invite and a new name go through, and it hears who writes on which site", ctx do
      %{site: %{id: site_id}, admin: %{id: admin_id} = admin} = ctx
      opts = [actor: admin, tenant: site_id]

      assert {:ok, _} = create(:invite, %{email: unique_email("keyless")}, opts)

      assert_received {:account_before_save, :invite,
                       %{actor: %{id: ^admin_id}, site_id: ^site_id}}

      assert {:ok, %{name: "Till"}} = update(ctx.keyless, :tenant_update, %{name: "Till"}, opts)

      assert {:ok, _} =
               create(
                 :master_invite,
                 %{email: unique_email("keyless"), site_id: site_id},
                 actor: ctx.master
               )

      assert_received {:account_before_save, :master_invite, _meta}
    end

    test "a write the admin may not make is refused before the plugin hears it", ctx do
      # Granting takes the permission area too, which this admin does not hold.
      [permission] = ctx.admin.permissions

      assert {:error, _refused} =
               create(
                 :tenant_create,
                 Map.merge(passwords(), %{
                   email: unique_email("keyless"),
                   permission_ids: [permission.id]
                 }),
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      refute_received {:account_before_save, :tenant_create, _meta}
    end
  end

  test "with no plugin every admin write is saved", ctx do
    for {action, write} <- writes(ctx), do: assert({:ok, %User{}} = write.(), "#{action}")
  end

  test "while its plugins cannot run, the write is refused with a sentence", ctx do
    EventCannotRun.stub!(@event)

    for {action, write} <- writes(ctx) do
      assert {:error, %Ash.Error.Invalid{} = error} = write.(), "#{action}"
      assert Exception.message(error) =~ "an extension that checks it is not running"
    end
  end

  test "a plugin names the event by its resource" do
    assert PluginBeforeHook.save_event_name(User) == @event
  end
end
