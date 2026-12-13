# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.WidgetGearTest do
  @moduledoc """
  A dashboard card's gear saves through `MishkaCmsCore.Runtime.SiteSetting`'s widget action, the one
  an agent runs, a master's through `master_put_widget_settings`: a value the widget takes is the
  admin's own, and a save holding one it refuses writes nothing. The action is seen on Ash's own
  telemetry.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Dashboard.Widget
  alias MishkaCmsCore.Dashboard.Widgets.RecentActivity
  alias MishkaCmsCore.Runtime.SiteSetting
  alias MishkaCmsCore.Runtime.States.SiteState

  require Ash.Query

  @password "Password123!"

  setup %{conn: conn} do
    SiteState.clear()
    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })

    :persistent_term.put(:mishka_installed, true)

    on_exit(fn ->
      :persistent_term.erase(:mishka_installed)
      SiteState.clear()
    end)

    test_pid = self()
    handler = "widget-gear-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:ash, :runtime, :action, :stop],
      fn _event, _measurements, %{resource: resource, action: action}, _config ->
        if resource == SiteSetting, do: send(test_pid, {:setting_action, action})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    admin = admin!()
    :ok = MishkaCmsCore.Test.Installer.await([RecentActivity])

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> log_in(admin)

    %{conn: conn, site: site, admin: admin}
  end

  defp count(admin) do
    admin
    |> Widget.collect()
    |> Enum.find(&(&1.id == "recent-activity"))
    |> Widget.config(admin)
    |> Map.fetch!("count")
  end

  test "the gear saves a value the widget takes through the master twin", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    render_change(view, "save_widget_config", %{"id" => "recent-activity", "count" => "9"})

    assert_receive {:setting_action, :master_put_widget_settings}
    assert count(admin) == 9
  end

  test "a value the widget refuses writes nothing", %{conn: conn, admin: admin} do
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    render_change(view, "save_widget_config", %{"id" => "recent-activity", "count" => "x"})

    assert_receive {:setting_action, :master_put_widget_settings}
    assert count(admin) == 6
  end

  defp unique, do: System.unique_integer([:positive])

  defp admin! do
    {:ok, user} =
      User
      |> Ash.Changeset.for_create(
        :register_with_password,
        %{
          email: "row-#{unique()}@example.com",
          password: @password,
          password_confirmation: @password
        },
        authorize?: false
      )
      |> Ash.create()

    UserPermission
    |> Ash.Changeset.for_create(:assign, %{}, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:user_id, user.id)
    |> Ash.Changeset.force_change_attribute(:permission_id, permission!("*").id)
    |> Ash.create!(authorize?: false)

    user
  end

  defp permission!(name) do
    case Permission |> Ash.Query.filter(name == ^name) |> Ash.read_one(authorize?: false) do
      {:ok, nil} ->
        Permission
        |> Ash.Changeset.for_create(:create, %{name: name}, authorize?: false)
        |> Ash.create!()

      {:ok, permission} ->
        permission
    end
  end

  defp log_in(conn, user) do
    conn
    |> Plug.Test.init_test_session(%{})
    |> Plug.Conn.put_session(:master_mode, true)
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end
end
