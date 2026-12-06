# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.ActivityDrawerTest do
  @moduledoc """
  The Activity page lists the emails the CMS sent (the Source filter's Emails), and a row's Details
  opens the email's own drawer (`MishkaCmsCore.Activity.Sources.Mail.drawer/1`): the subject, its
  chips, the provider's reason in a red note, the address in a fixed-width face under Sent to, how
  it went as a dotted list, its provider and the note that its text is not kept.
  """
  use MishkaCmsCore.ConnCase, async: true

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  import MishkaCmsCore.Test.Admin, only: [build_conn_for_host: 1]

  alias MishkaCmsCore.Mail.Delivery

  @repo Application.compile_env!(:mishka_cms_core, :repo)
  @path "/admin/dashboard/runtime/activity"

  setup do
    site = create_site!(active: true)
    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    @repo.query!("DELETE FROM cms_mail_deliveries WHERE site_id = $1", [Ecto.UUID.dump!(site.id)])

    {:ok, conn: build_conn_for_host(site.host), site: site, admin: admin}
  end

  test "an email row opens a drawer with its facts and no body", %{
    conn: conn,
    site: site,
    admin: admin
  } do
    Delivery
    |> Ash.Changeset.for_create(
      :record,
      %{
        site_id: site.id,
        purpose: "welcome",
        recipient: "ada@example.com",
        subject: "Welcome aboard",
        status: :failed,
        error: "The provider refused it"
      },
      authorize?: false,
      tenant: site.id
    )
    |> Ash.create!(authorize?: false)

    view = open(conn, admin, "#{@path}?activity_filter_kind=email")

    assert render(view) =~ "ada@example.com"

    view |> element("[data-role=row-actions] button", "Details") |> render_click()

    assert render(view) =~ "Welcome aboard"
    assert has_element?(view, "[data-role=activity-drawer-error]", "The provider refused it")
    assert has_element?(view, "[data-role=activity-drawer-fact].font-mono", "ada@example.com")
    assert has_element?(view, "[data-role=gervaz-panel-chip]", "1 try")
    assert has_element?(view, "[data-role=activity-drawer-section-title]", "Sent to")
    assert has_element?(view, "[data-role=activity-drawer-section-title]", "How it went")
    assert has_element?(view, "[data-role=activity-drawer-step][data-tone=danger]", "refused")
    assert has_element?(view, "[data-role=activity-drawer-section-title]", "Provider")
    assert has_element?(view, "[data-role=activity-drawer-note]", "is not kept")
  end

  defp open(conn, user, path) do
    {:ok, view, _html} =
      conn
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.put_session(:master_mode, is_nil(user.site_id))
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> live(path)

    render_async(view)
    view
  end
end
