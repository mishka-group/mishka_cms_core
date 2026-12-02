# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.AccountFormCancelTest do
  @moduledoc """
  Cancel on the Users and Permissions pages' edit form closes the modal, as on every other page —
  it used to empty the form and leave the modal open, the forms having no `on_cancel` hook to tell
  the page.
  """
  use MishkaCmsCore.ConnCase, async: false

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{Permission, User}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaGervaz.Resource.Info.Form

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
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    master =
      create_user_with_permissions!(["admin:dashboard:*"],
        password: @password,
        password_confirmation: @password
      )

    {:ok, conn: conn, site: site, master: master}
  end

  test "Cancel on a user's edit form closes the modal", ctx do
    writer = create_user!(site_id: ctx.site.id)
    view = open(ctx.conn, ctx.master, "/admin/dashboard/account/users")

    send(view.pid, {:row_action, "edit_user_modal", %{"id" => writer.id}})
    render_async(view)
    assert_push_event(view, "gervaz:exec-js", %{target: "user-details-modal"})

    cancel(view, User)

    assert_push_event(view, "gervaz:exec-js", %{target: "user-details-modal", js: js})
    assert js =~ "remove_class"
  end

  test "Cancel on a permission's edit form closes the modal", ctx do
    [permission] = ctx.master.permissions

    view = open(ctx.conn, ctx.master, "/admin/dashboard/account/permissions")

    send(view.pid, {:row_action, "edit_permission_modal", %{"id" => permission.id}})
    render_async(view)
    assert_push_event(view, "gervaz:exec-js", %{target: "permission-details-modal"})

    cancel(view, Permission)

    assert_push_event(view, "gervaz:exec-js", %{target: "permission-details-modal", js: js})
    assert js =~ "remove_class"
  end

  # TYPED CHANGES ARE NOT LOST TO A STRAY KEY. While the form holds what was typed, the close button
  # asks "Discard your changes?" in the admin question window (Keep editing leaves the window as it
  # was, Discard closes it) and Escape and a click outside leave the window open; the form
  # telling the page it holds changes is a message the page handles before the next render.
  for {path, add, modal, resource} <- [
        {"/admin/dashboard/account/users", "#add-user", "user-details-modal", User},
        {"/admin/dashboard/account/permissions", ~s(button[phx-click="permission_modal_add"]),
         "permission-details-modal", Permission}
      ] do
    @path path
    @add add
    @modal modal
    @resource resource

    test "#{inspect(resource)}'s Add window asks before closing over typed changes", ctx do
      view = open(ctx.conn, ctx.master, @path)
      view |> element(@add) |> render_click()

      assert closes_at_once?(view, @modal)

      view
      |> element("##{Form.component_id(@resource)}-form")
      |> render_change(%{"form" => typed(@resource)})

      refute closes_at_once?(view, @modal)

      view |> element("##{@modal}-close") |> render_click()
      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
      refute has_element?(view, "##{@modal} [data-confirm]")

      render_click(view, "question_cancel", %{})
      refute has_element?(view, "[data-role=gervaz-question]")
      refute closes_at_once?(view, @modal)

      view |> element("##{@modal}-close") |> render_click()
      flush_pushes(view)
      view |> element("[data-role=gervaz-question] form") |> render_submit()

      assert_push_event(view, "gervaz:exec-js", %{target: @modal, js: js})
      assert js =~ "remove_class"
      assert closes_at_once?(view, @modal)

      view |> element(@add) |> render_click()

      assert closes_at_once?(view, @modal)
    end
  end

  defp typed(User), do: %{"email" => "typed-#{System.unique_integer([:positive])}@example.com"}
  defp typed(Permission), do: %{"name" => "admin:dashboard:typed"}

  # The pushes the window's opening sent, out of the way of the one its closing sends.
  defp flush_pushes(%{proxy: {ref, _topic, _pid}} = view) do
    receive do
      {^ref, {:push_event, _event, _payload}} -> flush_pushes(view)
    after
      0 -> :ok
    end
  end

  defp closes_at_once?(view, modal) do
    has_element?(view, "##{modal} [role=dialog][phx-window-keydown]") and
      has_element?(view, "##{modal}-container[phx-click-away]") and
      not has_element?(view, "##{modal}-close[phx-value-ask]")
  end

  defp cancel(view, resource) do
    view
    |> element("##{Form.component_id(resource)}-form-wrapper button", "Cancel")
    |> render_click()
  end

  defp open(conn, user, path) do
    {:ok, view, _html} =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(user.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(path)

    view
  end
end
