# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.HeadCodeModalTest do
  @moduledoc """
  The Pages screen's "Head code" modal, driven through the real page: a master holding the section
  opens it, writes an entry through its Gervaz form and sees it served, reads what extensions add,
  and finds the entries that reach a page on that page's Configuration tab. A site admin is not
  offered it.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Accounts.{AdminSite, Permission, User, UserPermission}
  alias MishkaCmsCore.Runtime.{HeadCode, HeadCodes}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Test.Plugins.HeadCodeItems
  alias MishkaInstaller.Event.{Event, EventHandler}

  require Ash.Query

  @moduletag :capture_log

  @password "Password123!"
  @path "/admin/dashboard/runtime/pages"
  @await 5_000
  @plausible ~s(<script defer src="https://plausible.io/js/script.js"></script>)

  setup %{conn: conn} do
    snapshot = SiteState.snapshot()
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
      SiteState.restore(snapshot)
    end)

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])

    {:ok, conn: conn, site: site}
  end

  defp permission!(name) do
    Permission
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> create_permission!(name: name)
      permission -> permission
    end
  end

  defp admin!(permissions, site_id \\ nil) do
    n = System.unique_integer([:positive])

    {:ok, user} =
      User
      |> Ash.Changeset.for_create(
        :register_with_password,
        %{
          email: "head-code-#{n}@example.com",
          password: @password,
          password_confirmation: @password
        },
        authorize?: false
      )
      |> then(&if(site_id, do: Ash.Changeset.set_tenant(&1, site_id), else: &1))
      |> Ash.create()

    for name <- permissions do
      UserPermission
      |> Ash.Changeset.for_create(:assign, %{}, authorize?: false)
      |> Ash.Changeset.force_change_attribute(:user_id, user.id)
      |> Ash.Changeset.force_change_attribute(:permission_id, permission!(name).id)
      |> Ash.create!(authorize?: false)
    end

    user
  end

  defp log_in(conn, user) do
    conn
    |> Plug.Test.init_test_session(%{})
    |> Plug.Conn.put_session(:master_mode, true)
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  defp open(conn) do
    {:ok, view, _html} = live(conn, @path)
    render_async(view, @await)
    view
  end

  defp settle(view) do
    _handled = :sys.get_state(view.pid)
    render_async(view, @await)
    view
  end

  defp entry!(site, attrs \\ %{}) do
    Ash.create!(
      HeadCode,
      Map.merge(%{site_id: site.id, name: "Plausible", code: @plausible, published: true}, attrs),
      action: :master_create,
      authorize?: false
    )
  end

  defp open_head_code(view) do
    view |> element("#head-code-open") |> render_click()
    settle(view)
  end

  test "the Head code button sits in one row with + Add Page", %{conn: conn} do
    view = conn |> log_in(admin!(["*"])) |> open()

    assert has_element?(view, "#pages-header-actions.flex.items-center #head-code-open")
    assert has_element?(view, "#pages-header-actions.flex.items-center #add-page-main")
  end

  test "a master of the section adds an entry through the form, and it is served", %{
    conn: conn,
    site: site
  } do
    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code()

    assert has_element?(view, "#head-codes-table")

    view |> element("#head-code-add") |> render_click()
    settle(view)

    view
    |> element("#head_code_form-form")
    |> render_submit(%{
      "form" => %{
        "site_id" => site.id,
        "name" => "Plausible",
        "code" => @plausible <> ~s|<div onclick="x()">no</div>|,
        "scope" => "all",
        "origins" => ["https://plausible.io"],
        "published" => "true"
      }
    })

    settle(view)

    assert [%{tag: "script"} = script] = HeadCodes.head(site.id, "/", %{path: "/"}, "n")
    assert {"src", "https://plausible.io/js/script.js"} in script.attrs
    assert HeadCodes.origins(site.id) == ["https://plausible.io"]
    refute has_element?(view, "#head-code-form")
  end

  defp unfold(view, entry) do
    view
    |> element(~s(#head-codes-table button[phx-click="expand_row"][phx-value-id="#{entry.id}"]))
    |> render_click()

    settle(view)
  end

  # What the browser sends when a JS command pushes `close_expanded` to the entries table.
  defp fold(view) do
    view |> with_target("#head-codes-table") |> render_click("close_expanded", %{})
    settle(view)
  end

  defp pushes_fold?(ops),
    do: ["push", %{"event" => "close_expanded", "target" => "#head-codes-table"}] in ops

  test "Edit unfolds the row to its form, one row at a time, and Cancel folds it", %{
    conn: conn,
    site: site
  } do
    first = entry!(site)
    second = entry!(site, %{name: "Probe"})

    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code() |> unfold(first)

    assert has_element?(view, "#head-codes-table #head-code-row-form-#{first.id}")
    refute has_element?(view, "#head-code-form")

    unfold(view, second)

    assert has_element?(view, "#head-codes-table #head-code-row-form-#{second.id}")
    refute has_element?(view, "#head-code-row-form-#{first.id}")

    view |> element("#head-code-row-form-form button", "Cancel") |> render_click()
    settle(view)
    assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: js})
    assert pushes_fold?(Jason.decode!(js))

    fold(view)

    refute has_element?(view, "#head-code-row-form-#{second.id}")
  end

  test "saving the row's form updates the entry and folds the row", %{conn: conn, site: site} do
    entry = entry!(site)

    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code() |> unfold(entry)

    view
    |> element("#head-code-row-form-form")
    |> render_submit(%{"form" => %{"name" => "Plausible EU"}})

    settle(view)

    assert Ash.get!(HeadCode, entry.id, tenant: site.id, authorize?: false).name == "Plausible EU"
    assert_push_event(view, "gervaz:exec-js", %{js: js})
    assert pushes_fold?(Jason.decode!(js))

    fold(view)

    refute has_element?(view, "#head-code-row-form-#{entry.id}")
    assert has_element?(view, "#head-codes-table", "Plausible EU")
  end

  test "Add entry folds an open row and opens the new form", %{conn: conn, site: site} do
    entry = entry!(site)

    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code() |> unfold(entry)

    view |> element("#head-code-add") |> render_click()
    settle(view)

    assert has_element?(view, "#head-code-form")
    assert_push_event(view, "gervaz:exec-js", %{target: "head-codes-table", js: js})
    assert pushes_fold?(Jason.decode!(js))
    fold(view)
    refute has_element?(view, "#head-code-row-form-#{entry.id}")
  end

  defp add_from_an_extension do
    {:ok, _} =
      Event.write(%{
        name: HeadCodeItems,
        event: "runtime:page:head",
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile("runtime:page:head", :start, false)
    on_exit(fn -> Event.unregister(:name, HeadCodeItems, false) end)
  end

  defp second_site! do
    site = create_site!(name: "second-site", host: "second.test", active: true)

    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: true,
      master: false
    })

    site
  end

  defp extensions_of(site), do: "#head-code-extension-sites-site-#{site.id}"

  test "lists what extensions add to every site on All sites, apart from a site's own", %{
    conn: conn,
    site: site
  } do
    add_from_an_extension()
    entry!(site)
    other = second_site!()

    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code()

    for listed <- [site, other] do
      assert has_element?(view, extensions_of(listed) <> " [data-role=site-name]", listed.name)
      assert has_element?(view, extensions_of(listed), "extension-verify")
    end

    refute has_element?(view, "#head-code-extensions", "plausible.io/js/script.js")
  end

  test "says for each site on All sites that no extension adds anything", %{
    conn: conn,
    site: site
  } do
    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code()

    assert has_element?(
             view,
             extensions_of(site) <> " [data-role=site-note]",
             "No extension adds"
           )
  end

  test "lists the picked site's extensions alone for a master with one picked", %{
    conn: conn,
    site: site
  } do
    add_from_an_extension()
    other = second_site!()
    master = admin!(["*"])
    :ok = AdminSite.keep(master, other.id)

    view = conn |> log_in(master) |> open() |> open_head_code()
    assert has_element?(view, "#head-code-extensions", "extension-verify")
    refute has_element?(view, "#head-code-extension-sites")
    refute has_element?(view, extensions_of(site))
  end

  test "a page's Configuration tab names the entries that reach it, each opening its form", %{
    conn: conn,
    site: site
  } do
    page = create_page!(site_id: site.id, name: "pricing", path: "/pricing")
    entry = entry!(site, %{name: "Pricing pixel", scope: :only, paths: ["/pricing"]})
    _elsewhere = entry!(site, %{name: "About pixel", scope: :only, paths: ["/about"]})

    view = conn |> log_in(admin!(["*"])) |> open()

    send(view.pid, {:row_action, "edit_preview_modal", %{"id" => page.id}})
    settle(view)

    assert has_element?(view, "#runtime-preview-head-code", "Pricing pixel")
    refute has_element?(view, "#runtime-preview-head-code", "About pixel")

    view |> element("#runtime-preview-head-code-#{entry.id}") |> render_click()
    settle(view)

    assert has_element?(view, "#head-code-form")
  end

  describe "a master with a site picked in the top bar" do
    setup %{conn: conn, site: site} do
      master = admin!(["*"])
      :ok = AdminSite.keep(master, site.id)
      other = create_site!(name: "Shop", host: "shop.test", active: true)

      {:ok, conn: log_in(conn, master), master: master, other: other}
    end

    test "sees whose entries these are, and only the picked site's", ctx do
      mine = entry!(ctx.site)
      theirs = entry!(ctx.other, %{name: "Shop pixel"})
      view = ctx.conn |> open() |> open_head_code()

      assert view |> element("#head-code-site") |> render() |> unmarked() =~
               "The entries of localhost. No other site gets them."

      assert has_element?(view, "#head-codes-table", mine.name)
      refute has_element?(view, "#head-codes-table", theirs.name)
    end

    test "adds an entry for that site with no site to choose, and edits it", ctx do
      view = ctx.conn |> open() |> open_head_code()
      view |> element("#head-code-add") |> render_click()
      settle(view)
      refute has_element?(view, "#head_code_form-form [name='form[site_id]']")

      view
      |> form("#head_code_form-form", %{"form" => %{"name" => "Plausible", "code" => @plausible}})
      |> render_submit()

      settle(view)

      assert [entry] = Ash.read!(HeadCode, action: :read_any, authorize?: false)
      assert entry.site_id == ctx.site.id

      view = ctx.conn |> open() |> open_head_code() |> unfold(entry)

      view
      |> form("#head-code-row-form-form", %{"form" => %{"name" => "Plausible EU"}})
      |> render_submit()

      settle(view)

      assert Ash.get!(HeadCode, entry.id, tenant: ctx.site.id, authorize?: false).name ==
               "Plausible EU"
    end

    test "opens no other site's entry", ctx do
      theirs = entry!(ctx.other, %{name: "Shop pixel"})
      view = open(ctx.conn)

      render_click(view, "head_code_edit", %{"id" => theirs.id})
      settle(view)

      assert has_element?(view, "#head-code-form")
      refute render(view) =~ "Shop pixel"
    end
  end

  test "a master on All sites reads that the entries are every site's", %{conn: conn} do
    view = conn |> log_in(admin!(["*"])) |> open() |> open_head_code()

    assert has_element?(view, "#head-code-site", "The entries of every site.")
  end

  test "a site admin is not offered head code", %{conn: conn, site: site} do
    view = conn |> log_in(admin!(["admin:dashboard:*"], site.id)) |> open()

    refute has_element?(view, "#head-code-open")
  end
end
