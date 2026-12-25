# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.PluginHooksTest do
  @moduledoc """
  The reusable plugin-hook notifier this library adds to its resources really does dispatch
  `cms_core:<resource>:after_<action>` when the real Ash action runs — asserted end to end through the
  live `MishkaInstaller` event engine, not by inspecting the notifier.

  Each extension proves the same for its own resources; see `MishkaDocument.PluginHooksTest`.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaInstaller.Event.{Event, EventHandler}
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  alias MishkaCmsCore.Test.Plugins.{
    AccountsUserAfterRegister,
    AuthAccountWithheld,
    CorePageAfterCreate,
    CorePageAfterSave,
    CorePageBeforeCreate
  }

  @probes [
    {CorePageAfterCreate, "cms_core:page:after_create"},
    {CorePageAfterSave, "cms_core:page:after_save"},
    {CorePageBeforeCreate, "cms_core:page:before_create"},
    {AccountsUserAfterRegister, "cms_core:user:after_register_with_password"},
    {AuthAccountWithheld, "auth:account:withheld"}
  ]

  setup do
    Process.register(self(), :__plugin_hook_probe__)

    for {module, event} <- @probes, do: register_plugin(module, event)

    on_exit(fn ->
      for {module, _event} <- @probes, do: Event.unregister(:name, module, false)
    end)

    :ok
  end

  test "content: page :create dispatches cms_core:page:after_create" do
    page = create_page!()
    id = page.id

    assert_receive {:core_page_after_create, ^id, _meta}
  end

  describe "cms_core:page:after_save" do
    test "follows a create, with the record and its site" do
      site = create_site!()
      page = create_page!(site_id: site.id, title: "Made")
      {id, site_id} = {page.id, site.id}

      assert_receive {:core_page_after_save, ^id, "Made", %{site_id: ^site_id}}
    end

    test "follows an update too, whatever the action is called" do
      page = create_page!(title: "Before")
      id = page.id
      assert_receive {:core_page_after_save, ^id, "Before", _meta}

      page
      |> Ash.Changeset.for_update(:master_update, %{title: "After"}, authorize?: false)
      |> Ash.update!()

      assert_receive {:core_page_after_save, ^id, "After", _meta}
    end

    test "is named for any resource by save_event_name/1" do
      assert PluginHook.save_event_name(MishkaCmsCore.Runtime.Page) == "cms_core:page:after_save"
    end
  end

  describe "meta.origin" do
    @origin %{workflow_id: "w-1", run_id: "r-1", depth: 1}

    test "is the origin a write carried in its shared context, for the after events" do
      page = create_page!(title: "Before")
      id = page.id
      assert_receive {:core_page_after_save, ^id, "Before", %{origin: nil}}

      page
      |> Ash.Changeset.for_update(:master_update, %{title: "After"}, authorize?: false)
      |> Ash.update!(context: %{shared: %{automation_origin: @origin}})

      assert_receive {:core_page_after_save, ^id, "After", %{origin: @origin}}
    end

    test "is read from the changeset's own context too" do
      page = create_page!(title: "Before")
      id = page.id

      page
      |> Ash.Changeset.for_update(:master_update, %{title: "Own"},
        authorize?: false,
        context: %{automation_origin: @origin}
      )
      |> Ash.update!()

      assert_receive {:core_page_after_save, ^id, "Own", %{origin: @origin}}
    end

    test "is handed to a before event, and nil for a person's own write" do
      site = create_site!()

      for {title, context} <- [{"Run's", %{shared: %{automation_origin: @origin}}}, {"Own", %{}}] do
        MishkaCmsCore.Runtime.Page
        |> Ash.Changeset.for_create(
          :create,
          %{title: title, path: "/p-#{System.unique_integer([:positive])}", template: "<p>x</p>"},
          tenant: site.id,
          authorize?: false
        )
        |> Ash.create!(context: context)
      end

      assert_receive {:core_page_before_create, "Run's", %{origin: @origin, site_id: site_id}}
      assert site_id == site.id
      assert_receive {:core_page_before_create, "Own", %{origin: nil}}
    end

    test "comes with the site of a page a master makes, whose event has the same name" do
      site = create_site!()
      create_page!(site_id: site.id, title: "A master's")

      assert_receive {:core_page_before_create, "A master's", %{site_id: site_id}}
      assert site_id == site.id
    end

    test "is nil when the context holds no map under the key" do
      assert PluginHook.origin(%{context: %{automation_origin: "w-1"}}) == nil
      assert PluginHook.origin(nil) == nil
    end
  end

  test "accounts: user registration dispatches cms_core:user:after_register_with_password" do
    user = create_user!()
    id = user.id

    assert_receive {:accounts_user_after_register, ^id, _meta}
  end

  describe "auth:account:withheld" do
    # A notification's `actor` is an account its recipient reaches through another resource.
    setup do
      site = create_site!()
      author = create_user!(site_id: site.id)
      recipient = create_user!(site_id: site.id)

      notification =
        MishkaCmsCore.Notify.Notification
        |> Ash.Changeset.for_create(
          :deliver,
          %{type: "test:caused", title: "Caused", user_id: recipient.id, actor_id: author.id},
          tenant: site.id,
          authorize?: false
        )
        |> Ash.create!()

      {:ok, site: site, recipient: recipient, notification: notification}
    end

    test "is announced when the account's site and permissions are held back from a caller", %{
      site: site,
      recipient: recipient,
      notification: notification
    } do
      Ash.load!(notification, [actor: [:site, :permissions]], actor: recipient, tenant: site.id)

      assert_receive {:account_withheld, withheld}
      assert Enum.sort(withheld) == [:permissions, :site]
    end

    test "is not announced for an admin, who is held back nothing", %{
      site: site,
      notification: notification
    } do
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

      Ash.load!(notification, [actor: [:site, :permissions]], actor: admin, tenant: site.id)

      refute_receive {:account_withheld, _withheld}, 200
    end
  end

  defp register_plugin(module, event) do
    {:ok, _} =
      Event.write(%{
        name: module,
        event: event,
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile(event, :start, false)
  end
end
