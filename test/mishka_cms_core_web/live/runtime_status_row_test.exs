# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.RuntimeStatusRowTest do
  @moduledoc """
  A runtime table's expanded row reads `MishkaCmsCore.Runtime.RuntimeArtifact`'s status action, the
  one an agent runs, a master's through `master_status`: one read when a row opens, none for the
  rows nobody opened. The reads are counted on Ash's own action telemetry.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Runtime.RuntimeArtifact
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
    handler = "runtime-status-row-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:ash, :runtime, :action, :stop],
      fn _event, _measurements, %{resource: resource, action: action}, _config ->
        if resource == RuntimeArtifact, do: send(test_pid, {:status_read, action})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> log_in(admin!())

    %{conn: conn, site: site}
  end

  test "opening a row reads its status once, through the master twin, and no other row's", %{
    conn: conn,
    site: site
  } do
    opened = create_layout!(site_id: site.id, name: "row-open-#{unique()}", path: "/row-open")
    _closed = create_layout!(site_id: site.id, name: "row-shut-#{unique()}", path: "/row-shut")

    {:ok, view, _html} = live(conn, "/admin/dashboard/runtime/layouts")
    render_async(view)
    refute_received {:status_read, _action}

    view |> with_target("#layouts-table") |> render_click("expand_row", %{"id" => opened.id})
    render_async(view)

    assert_receive {:status_read, :master_status}
    refute_received {:status_read, _second}
    assert unmarked(render(view)) =~ "Current status for #{opened.name}"
  end

  test "a row whose record has gone says so instead of failing", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/runtime/layouts")

    send(view.pid, {:expand_row, Ecto.UUID.generate()})
    render_async(view)

    assert_receive {:status_read, :master_status}
    assert Process.alive?(view.pid)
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
