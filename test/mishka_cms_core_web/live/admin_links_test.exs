# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.AdminLinksTest do
  @moduledoc """
  Every link a dashboard page of the core draws leads to a page: each page of
  `MishkaCmsCoreWeb.Routes` is opened as a master, and each address it links to under
  `/admin` is looked up in the router.

  `async: false`: the site of a request is read from the site state, which is process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Factory
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Runtime.States.SiteState

  @pages for {:live, path, _view, _action} <- MishkaCmsCoreWeb.Routes.routes(:admin),
             do: "/admin/dashboard" <> String.trim_trailing(path, "/")

  setup %{conn: conn} do
    SiteState.clear()
    :persistent_term.put(:mishka_installed, true)
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    [name: "localhost", host: "localhost", active: true, master: true]
    |> create_site!()
    |> Map.take([:id, :name, :host, :priority, :active, :master])
    |> SiteState.save()

    signed_in =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])
      |> Plug.Test.init_test_session(%{master_mode: true})
      |> AshAuthentication.Plug.Helpers.store_in_session(create_user_with_permissions!(["*"]))

    {:ok, conn: signed_in}
  end

  defp links(view) do
    view
    |> render_async(5_000)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s|a[href^="/admin"]|)
    |> LazyHTML.attribute("href")
    |> Enum.uniq()
  end

  defp leads_nowhere?(href) do
    path = URI.parse(href).path
    Phoenix.Router.route_info(MishkaCmsCore.TestRouter, "GET", path, "localhost") == :error
  end

  for page <- @pages do
    test "of #{page} each lead to a page", %{conn: conn} do
      {:ok, view, _html} = live(conn, unquote(page))
      links = links(view)
      GenServer.stop(view.pid)

      assert links != []
      assert Enum.filter(links, &leads_nowhere?/1) == []
    end
  end

  test "\"Back to Dashboard\" of the users page opens the dashboard", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/account/users")
    link = element(view, ~s|a[href="/admin/dashboard"]|, "Back to Dashboard")
    assert has_element?(link)
    render_async(view, 5_000)
    assert {:ok, home, _html} = link |> render_click() |> follow_redirect(conn)
    render_async(home, 5_000)
    GenServer.stop(home.pid)
  end
end
