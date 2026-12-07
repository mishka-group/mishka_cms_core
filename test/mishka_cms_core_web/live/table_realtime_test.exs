# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.TableRealtimeTest do
  @moduledoc """
  Every admin list follows its records live through gervaz's own realtime: the table's `realtime`
  section subscribes the page, and the page's `MishkaGervaz.Table.Realtime.attach/1` hands each
  broadcast to the table. A record written elsewhere, by another tab or a job, comes into the open
  list, changes in it, or leaves it, without a reload.

  Each test opens the real page, writes through the resource's own action outside the page, and
  waits on the page's process (`:sys.get_state/1`, then the table's reads) before it looks.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Runtime.{ErrorPageDraft, LayoutDraft, PageDraft, Stylesheet}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Test.RealtimeTableHostLive

  require Ash.Query

  @password "Password123!"
  @await 5_000
  @base "/admin/dashboard"

  setup %{conn: conn} do
    SiteState.clear()
    MishkaCmsCore.Settings.load_definitions()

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

    admin = create_admin!()

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> log_in(admin)

    {:ok, conn: conn, site: site, admin: admin}
  end

  describe "a list page shows a record written elsewhere" do
    test "Layouts", %{conn: conn, site: site} do
      view = open(conn, "/runtime/layouts")
      layout = create_layout!(site_id: site.id)

      assert shown?(settle(view), "layouts-table", layout.id)
    end

    test "JS hooks", %{conn: conn, site: site} do
      view = open(conn, "/runtime/js-hooks")
      hook = create_js_hook!(site_id: site.id)

      assert shown?(settle(view), "js-hooks-table", hook.id)
    end

    test "Stylesheets", %{conn: conn, site: site} do
      view = open(conn, "/runtime/stylesheets")

      stylesheet =
        Stylesheet
        |> Ash.Changeset.for_create(
          :master_create,
          %{name: "live-#{System.unique_integer([:positive])}", content: ".a{color:red}"},
          tenant: site.id,
          authorize?: false
        )
        |> Ash.create!(authorize?: false)

      assert shown?(settle(view), "stylesheets-table", stylesheet.id)
    end

    test "Error pages", %{conn: conn, site: site} do
      view = open(conn, "/runtime/error-pages")
      error_page = create_error_page!(site_id: site.id)

      assert shown?(settle(view), "error-pages-table", error_page.id)
    end

    test "Pages", %{conn: conn, site: site} do
      view = open(conn, "/runtime/pages")
      page = create_page!(site_id: site.id)

      assert shown?(settle(view), "pages-table", page.id)
    end

    test "Media", %{conn: conn, site: site} do
      view = open(conn, "/runtime/medias")
      media = create_media!(site_id: site.id)

      assert shown?(settle(view), "media-table", media.id)
    end

    test "Sites", %{conn: conn} do
      view = open(conn, "/runtime/sites")
      other = create_site!()

      assert shown?(settle(view), "sites-table", other.id)
    end

    test "Redirects", %{conn: conn, site: site} do
      view = open(conn, "/runtime/redirects")
      redirect = create_redirect!(site_id: site.id)

      assert shown?(settle(view), "redirects-table", redirect.id)
    end

    test "Users", %{conn: conn, site: site} do
      view = open(conn, "/account/users")
      user = create_user!(site_id: site.id)

      assert shown?(settle(view), "users-table", user.id)
    end

    test "Permissions", %{conn: conn} do
      view = open(conn, "/account/permissions")
      permission = create_permission!()

      assert shown?(settle(view), "permissions-table", permission.id)
    end
  end

  describe "the Email tab's history" do
    test "an email sent elsewhere comes in, and the provider's answer changes its row", %{
      conn: conn,
      site: site
    } do
      view = open(conn, "/settings?tab=email")
      recipient = unique_email("live")

      delivery =
        Delivery
        |> Ash.Changeset.for_create(
          :record,
          %{site_id: site.id, purpose: "test", recipient: recipient, status: :queued},
          tenant: site.id,
          authorize?: false
        )
        |> Ash.create!(authorize?: false)

      assert shown?(settle(view), "mail-deliveries", delivery.id)

      delivery
      |> Ash.Changeset.for_update(:mark, %{status: :failed, error: "Mailbox full"},
        tenant: site.id,
        authorize?: false
      )
      |> Ash.update!(authorize?: false)

      assert row(settle(view), "mail-deliveries", delivery.id) =~ "Mailbox full"
    end
  end

  describe "the editor's draft lists" do
    test "a page's draft saved elsewhere comes in, and one deleted leaves", %{
      conn: conn,
      site: site,
      admin: admin
    } do
      page = create_page!(site_id: site.id)

      view =
        host(conn, admin, PageDraft, %{source_page_id: page.id})

      draft =
        draft!(PageDraft, %{
          label: "Live draft",
          name: page.name,
          title: "Live",
          path: "/live-#{System.unique_integer([:positive])}",
          template: "<h1>live</h1>",
          source_page_id: page.id,
          site_id: site.id
        })

      assert render(settle(view)) =~ "Live draft"

      Ash.destroy!(draft, action: :master_destroy, authorize?: false)

      refute render(settle(view)) =~ "Live draft"
    end

    test "a draft of another page stays out", %{conn: conn, site: site, admin: admin} do
      page = create_page!(site_id: site.id)
      other = create_page!(site_id: site.id)
      view = host(conn, admin, PageDraft, %{source_page_id: page.id})

      draft!(PageDraft, %{
        label: "Not this page",
        name: other.name,
        title: "Other",
        path: "/other-#{System.unique_integer([:positive])}",
        template: "<h1>other</h1>",
        source_page_id: other.id,
        site_id: site.id
      })

      refute render(settle(view)) =~ "Not this page"
    end

    test "a layout's draft saved elsewhere comes in", %{conn: conn, site: site, admin: admin} do
      layout = create_layout!(site_id: site.id)
      view = host(conn, admin, LayoutDraft, %{source_layout_id: layout.id})

      draft!(LayoutDraft, %{
        label: "Layout draft",
        name: layout.name,
        path: "/ld-#{System.unique_integer([:positive])}",
        template: "<body>{@inner_content}</body>",
        source_layout_id: layout.id,
        site_id: site.id
      })

      assert render(settle(view)) =~ "Layout draft"
    end

    test "an error page's draft saved elsewhere comes in", %{
      conn: conn,
      site: site,
      admin: admin
    } do
      error_page = create_error_page!(site_id: site.id)
      view = host(conn, admin, ErrorPageDraft, %{source_error_page_id: error_page.id})

      draft!(ErrorPageDraft, %{
        label: "Error draft",
        name: error_page.name,
        path: "/ed-#{System.unique_integer([:positive])}",
        error_pages: [%{status: 404, template: "<h1>x</h1>"}],
        source_error_page_id: error_page.id,
        site_id: site.id
      })

      assert render(settle(view)) =~ "Error draft"
    end
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, @base <> path)
    render_async(view, @await)
    view
  end

  defp host(conn, admin, resource, path_params) do
    {:ok, view, _html} =
      live_isolated(conn, RealtimeTableHostLive,
        session: %{
          "resource" => resource,
          "current_user" => admin,
          "url_state" => %{path_params: path_params}
        }
      )

    render_async(view, @await)
    view
  end

  defp draft!(resource, attrs) do
    resource
    |> Ash.Changeset.for_create(:master_create, attrs, authorize?: false)
    |> Ash.create!(authorize?: false)
  end

  # The broadcast is in the page's mailbox once the write returns: the page hands it on as it reads
  # its mail, and the table reads the row once the burst is over.
  defp settle(view) do
    _handled = :sys.get_state(view.pid)
    render_async(view, @await)
    view
  end

  defp shown?(view, table, id), do: has_element?(view, ~s(##{table} [id$="-#{id}"]))

  defp row(view, table, id), do: view |> element(~s(##{table} [id$="-#{id}"])) |> render()

  defp create_admin! do
    {:ok, user} =
      User
      |> Ash.Changeset.for_create(
        :register_with_password,
        %{
          email: unique_email("realtime"),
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
