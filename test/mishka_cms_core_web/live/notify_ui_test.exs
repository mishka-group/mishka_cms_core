# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.NotifyUITest do
  @moduledoc """
  Phase 3 UI — the Settings → Notifications tab (admin toggles which notifications a site receives)
  and the live topbar bell badge, mounted through the real admin chrome.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaGervaz.UIAdapters.Tailwind

  @password "Password123!"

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
    on_exit(fn -> :persistent_term.erase(:mishka_installed) end)

    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])

    {:ok, conn: conn}
  end

  test "the settings notifications tab renders the notification toggles", %{conn: conn} do
    admin = create_admin("boss@example.com")
    conn = log_in(conn, admin)

    {:ok, view, _html} = live(conn, "/admin/dashboard/settings")

    html = render_patch(view, "/admin/dashboard/settings?tab=notifications")

    assert has_element?(view, "#settings-form")
    assert html =~ "Delete read notifications after (days)"
    # Fields are split into sub-sections; retention settings sit under a "Retention" heading.
    assert has_element?(view, "#settings-form h3", "Retention")
  end

  test "the Preferences tab holds per-user settings with a 'Just for you' badge", %{conn: conn} do
    admin = create_admin("boss@example.com")
    conn = log_in(conn, admin)

    {:ok, view, _html} = live(conn, "/admin/dashboard/settings")

    html = render_patch(view, "/admin/dashboard/settings?tab=preferences")

    assert has_element?(view, "#settings-form")
    assert html =~ "Just for you"
    assert html =~ "User permission changes"
  end

  test "the bell badge + dropdown show unread notifications with a count", %{conn: conn} do
    admin = create_admin("boss@example.com")
    Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping A"})
    Notify.deliver({:user, admin.id}, %{type: "test:y", title: "Ping B"})

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    # The badge + dropdown list are read in a task after mount.
    html = render_async(view)
    assert html =~ "bg-[#5b57d6]"
    assert html =~ "2 unread"
    assert has_element?(view, "#topbar-notifs", "Ping A")
    assert has_element?(view, "#topbar-notifs", "Ping B")
  end

  test "Escape closes the bell's panel and the account menu, as a click away does", %{conn: conn} do
    admin = create_admin("boss@example.com")
    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    page = view |> render_async() |> LazyHTML.from_fragment()

    for panel <- ~w(#topbar-notifs #topbar-user) do
      node = LazyHTML.query(page, panel)

      assert LazyHTML.attribute(node, "phx-key") == ["Escape"]

      assert [close] = LazyHTML.attribute(node, "phx-window-keydown")
      assert ["hide", %{"to" => ^panel}] = close |> JSON.decode!() |> List.last()
      assert LazyHTML.attribute(node, "phx-click-away") == [close]
    end
  end

  test "the account menu opens with the focus on its first item, and Escape gives it back", %{
    conn: conn
  } do
    conn = log_in(conn, create_admin("boss@example.com"))
    {:ok, view, _html} = live(conn, "/admin/dashboard")
    page = view |> render_async() |> LazyHTML.from_fragment()

    ops = fn selector, name ->
      [js] = page |> LazyHTML.query(selector) |> LazyHTML.attribute(name)
      JSON.decode!(js)
    end

    assert [["toggle", %{"to" => "#topbar-user"}], ["focus_first", %{"to" => "#topbar-user"}]] =
             ops.("#topbar-user-trigger", "phx-click")

    # Only from inside the menu: an Escape pressed while it is shut moves nothing.
    assert [["focus", %{"to" => "#topbar-user-trigger:has(" <> inside}] | _hide] =
             ops.("#topbar-user", "phx-window-keydown")

    assert inside =~ "#topbar-user:focus-within"

    # The keys of gervaz's menus, from the gervaz that has them.
    keys =
      if function_exported?(Tailwind, :menu_hook, 0),
        do: [Function.capture(Tailwind, :menu_hook, 0).()],
        else: []

    assert page |> LazyHTML.query("#topbar-user") |> LazyHTML.attribute("phx-hook") == keys
  end

  test "'Mark all read' in the dropdown clears the unread badge and count", %{conn: conn} do
    admin = create_admin("boss@example.com")
    Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping A"})
    Notify.deliver({:user, admin.id}, %{type: "test:y", title: "Ping B"})

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    assert render_async(view) =~ "2 unread"

    view |> element("#topbar-notifs button", "Mark all read") |> render_click()
    settle(view)

    refute has_element?(view, "span.bg-red-500")
    refute has_element?(view, "#topbar-notifs button", "Mark all read")
  end

  test "a per-notification check marks just that one read, without navigating", %{conn: conn} do
    admin = create_admin("boss@example.com")
    Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping A"})
    Notify.deliver({:user, admin.id}, %{type: "test:y", title: "Ping B"})

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard")

    assert render_async(view) =~ "2 unread"

    id = first_unread_id(admin)
    view |> element("#bell-notif-#{id} button[phx-click='notify_read']") |> render_click()

    # Still on the dashboard, one fewer unread.
    assert settle(view) =~ "1 unread"
    assert has_element?(view, "#topbar-notifs")
  end

  test "the notifications inbox renders the user's notifications via the Gervaz table", %{
    conn: conn
  } do
    admin = create_admin("boss@example.com")
    Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Hello there", severity: :info})

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")

    # The Gervaz table loads its rows asynchronously; once loaded the card shows the notification.
    assert render_async(view) =~ "Hello there"
  end

  test "the inbox draws a bell for an icon that is not a hero- name, and still shows its rows", %{
    conn: conn
  } do
    admin = create_admin("boss@example.com")

    Notify.deliver({:user, admin.id}, %{
      type: "test:x",
      title: "Your export is ready",
      icon: "download"
    })

    Notify.deliver({:user, admin.id}, %{type: "test:y", title: "A shield one", icon: "hero-key"})

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")
    html = render_async(view)

    assert html =~ "Your export is ready"
    assert html =~ "A shield one"
    assert html =~ "hero-bell"
    assert html =~ "hero-key"
  end

  # ONE UPDATE AND ONE BROADCAST FOR ALL OF THEM: the inbox loads its first page again, and every
  # page the account has open, another tab's inbox and bell included, follows without a reload.
  test "'Mark all read' on the inbox shows every notification read, here and in another tab", %{
    conn: conn
  } do
    admin = create_admin("boss@example.com")

    for title <- ["Ping A", "Ping B"],
        do: Notify.deliver({:user, admin.id}, %{type: "test:x", title: title})

    conn = log_in(conn, admin)
    {:ok, inbox, _html} = live(conn, "/admin/dashboard/notifications")
    {:ok, other, _html} = live(conn, "/admin/dashboard/notifications")

    for view <- [inbox, other] do
      render_async(view)
      assert rows(view, "Mark read") == 2
    end

    inbox |> element("#notifs-mark-all-read") |> render_click()

    for view <- [inbox, other] do
      settle(view)
      assert rows(view, "Mark read") == 0
      assert rows(view, "Read") == 2
      refute has_element?(view, "#topbar-notifs button", "Mark all read")
    end
  end

  # The account's own topics are the bell's, which hands each broadcast to the inbox table through
  # gervaz's realtime (`MishkaGervaz.Table.Realtime.forward/1`): no page names its table.
  test "a notification delivered elsewhere comes into the open inbox, and one read elsewhere reads",
       %{conn: conn} do
    admin = create_admin("boss@example.com")

    conn = log_in(conn, admin)
    {:ok, inbox, _html} = live(conn, "/admin/dashboard/notifications")
    render_async(inbox)
    refute has_element?(inbox, ~s([data-role="nrow"]), "Arrived live")

    Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Arrived live"})

    settle(inbox)
    assert has_element?(inbox, ~s([data-role="nrow"]), "Arrived live")
    assert rows(inbox, "Mark read") == 1

    Notification
    |> Ash.Query.filter(title == "Arrived live")
    |> Ash.read_one!(authorize?: false)
    |> Ash.Changeset.for_update(:mark_read, %{}, actor: admin, tenant: admin.site_id)
    |> Ash.update!()

    settle(inbox)
    assert rows(inbox, "Mark read") == 0
    assert rows(inbox, "Read") == 1
  end

  # The question is the browser's own confirm (`data-confirm`), so a browser that dismisses it sends
  # nothing; answered, the row leaves the inbox and stays gone after a reload.
  test "Delete on the inbox asks first, then removes only that row, for good", %{conn: conn} do
    admin = create_admin("boss@example.com")

    for title <- ["Drop me", "Keep me"],
        do: Notify.deliver({:user, admin.id}, %{type: "test:x", title: title})

    drop = Ash.read_one!(Ash.Query.filter(Notification, title == "Drop me"), authorize?: false)

    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")
    render_async(view)

    delete =
      element(view, ~s([data-role="nrow"] button[title="Delete"][phx-value-id="#{drop.id}"]))

    assert delete |> render() |> unmarked() =~
             ~s(data-confirm="Delete the notification “Drop me”?")

    render_click(delete)
    refute settle(view) =~ "Drop me"
    assert render(view) =~ "Keep me"

    {:ok, reloaded, _html} = live(conn, "/admin/dashboard/notifications")
    html = render_async(reloaded)
    refute html =~ "Drop me"
    assert html =~ "Keep me"
  end

  # A producer that tells many at once (Automation's reminders come sixteen at a time) costs an open
  # page two reads of the bell, not two per notification, and none of them in the page's process.
  test "a burst of notifications reads the bell twice, whatever its size", %{conn: conn} do
    admin = create_admin("boss@example.com")
    conn = log_in(conn, admin)
    {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")
    render_async(view)

    me = self()
    handler = "bell-reads-#{inspect(me)}"

    :telemetry.attach(
      handler,
      [:mishka_cms_core, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if query =~ ~s|count(*)| and query =~ ~s|FROM "cms_notifications"| and
             query =~ ~s|"read_at"::timestamp IS NULL|,
           do: send(me, {:bell_counted, self()})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    # The page takes the sixteen broadcasts one after another, as a busy page does.
    :sys.suspend(view.pid)
    for n <- 1..16, do: Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping #{n}"})
    :sys.resume(view.pid)

    html = settle(view)
    assert unmarked(html) =~ "16 unread"
    counted = collect_counted([])
    assert [_, _] = counted
    refute view.pid in counted
  end

  test "'Mark all read' sends one broadcast for all the notifications it reads" do
    admin = create_admin("boss@example.com")

    for title <- ["Ping A", "Ping B", "Ping C"],
        do: Notify.deliver({:user, admin.id}, %{type: "test:x", title: title})

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "notification:#{admin.id}:updated")

    assert :ok = Notify.mark_all_read(admin)

    assert_receive %Phoenix.Socket.Broadcast{topic: "notification:" <> _}
    refute_received %Phoenix.Socket.Broadcast{topic: "notification:" <> _}
    assert unread(admin) == []
  end

  # A NOTIFICATION CAN POINT OUTSIDE THE PAGE'S LIVE_SESSION — a mention in the visual editor points
  # into the editor's own — and LiveView refuses a live navigation across that boundary, logs
  # "unauthorized live_redirect" and falls back to a page load. `/probe-editor/…` is routed in no
  # admin session here; `/admin/dashboard/notifications` is in the admin's own.
  describe "following a notification's link" do
    setup %{conn: conn} do
      admin = create_admin("boss@example.com")
      %{admin: admin, conn: log_in(conn, admin)}
    end

    test "from the bell, a page outside the admin's session is a page load", %{
      conn: conn,
      admin: admin
    } do
      Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping", link: "/probe-editor/x"})
      {:ok, view, _html} = live(conn, "/admin/dashboard")
      _loaded = render_async(view)

      open =
        element(view, "#bell-notif-#{first_unread_id(admin)} button[phx-click='notify_open']")

      assert {:error, {:redirect, %{to: "/probe-editor/x"}}} = render_click(open)
    end

    test "from the bell, a page inside the admin's session stays a live navigation", %{
      conn: conn,
      admin: admin
    } do
      link = "/admin/dashboard/notifications"
      Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping", link: link})
      {:ok, view, _html} = live(conn, "/admin/dashboard")
      _loaded = render_async(view)

      open =
        element(view, "#bell-notif-#{first_unread_id(admin)} button[phx-click='notify_open']")

      # The inbox opens on the notification's own severity, an info one's here.
      tab = link <> "?notifs_filter_severity=info"
      assert {:error, {:live_redirect, %{to: ^tab}}} = render_click(open)
    end

    test "from the bell, a link that is not a path of this app only marks it read", %{
      conn: conn,
      admin: admin
    } do
      Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping", link: "//elsewhere.test"})

      {:ok, view, _html} = live(conn, "/admin/dashboard")
      _loaded = render_async(view)

      id = first_unread_id(admin)
      view |> element("#bell-notif-#{id} button[phx-click='notify_open']") |> render_click()

      assert has_element?(view, "#topbar-notifs"), "still on the dashboard"
      assert unread(admin) == [], "and the notification is read"
    end

    test "from the bell, a file is a download link that keeps the page and marks it read", %{
      conn: conn,
      admin: admin
    } do
      link = "/probe-editor/file.csv"

      Notify.deliver({:user, admin.id}, %{
        type: "test:x",
        title: "Your file",
        link: link,
        metadata: %{"download" => true}
      })

      {:ok, view, _html} = live(conn, "/admin/dashboard")
      _loaded = render_async(view)
      id = first_unread_id(admin)

      file = element(view, ~s(#bell-notif-#{id} a[download][href="#{link}"]))
      assert has_element?(file)
      refute has_element?(view, "#bell-notif-#{id} button[phx-click='notify_open']")

      render_click(file)

      assert has_element?(view, "#topbar-notifs"), "still on the dashboard"
      assert unread(admin) == [], "and the notification is read"
    end

    test "from the inbox, a file's title is a download link", %{conn: conn, admin: admin} do
      Notify.deliver({:user, admin.id}, %{
        type: "test:x",
        title: "Your file",
        link: "/probe-editor/file.csv",
        metadata: %{download: true}
      })

      {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")

      links =
        view
        |> render_async()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s(a[download][href="/probe-editor/file.csv"]))

      refute Enum.empty?(links), "the file's title is not a download link"
    end

    # A table cell renders from the record alone, with no socket to ask the router, so the inbox's
    # link is always the plain one.
    test "from the inbox, the title is a plain link", %{conn: conn, admin: admin} do
      Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping", link: "/probe-editor/x"})
      {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")

      links =
        view
        |> render_async()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s(a[href="/probe-editor/x"]))

      refute Enum.empty?(links), "the title is not a link to the notification's page"
      assert LazyHTML.attribute(links, "data-phx-link") == []
    end
  end

  describe "the inbox's Status filter in the URL" do
    setup %{conn: conn} do
      admin = create_admin("boss@example.com")
      Notify.deliver({:user, admin.id}, %{type: "test:x", title: "Ping A"})
      :ok = Notify.mark_all_read(admin)
      Notify.deliver({:user, admin.id}, %{type: "test:y", title: "Ping B"})

      %{conn: log_in(conn, admin)}
    end

    test "is written under a plain key, and a reload keeps the filter", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/dashboard/notifications")
      render_async(view)
      assert_patch(view)

      view
      |> form("#notifications-table_notifications-filter", %{"read" => "true"})
      |> render_change()

      render_async(view)

      query = view |> assert_patch() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      assert query["notifs_filter_read"] == "true"
      refute Enum.any?(Map.keys(query), &String.contains?(&1, "?")), "a `?` in a URL key"
      assert rows(view, "Read") == 1
      assert rows(view, "Mark read") == 0

      {:ok, reloaded, _html} =
        live(conn, "/admin/dashboard/notifications?notifs_filter_read=true")

      render_async(reloaded)

      assert rows(reloaded, "Read") == 1
      assert rows(reloaded, "Mark read") == 0
    end
  end

  # ── helpers (mirrors dashboard_home_test) ───────────────────────────────────

  # The inbox rows offering the row action titled `title`: "Mark read" on an unread one, "Read" on
  # a read one.
  defp rows(view, title) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([data-role="nrow"] button[title="#{title}"]))
    |> Enum.count()
  end

  # The broadcast reaches the page, which hands it to its table with `send_update/3`, a message of
  # its own: a round trip for each, then the load the table starts.
  defp collect_counted(acc) do
    receive do
      {:bell_counted, pid} -> collect_counted([pid | acc])
    after
      0 -> acc
    end
  end

  # A click reads the bell, and the broadcast of the row it changed asks for one more read while that
  # one runs: the first answer is then dropped and the second read starts only once it is in. The
  # first `render_async/1` waits for the read running now, the second for the one it started.
  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
    render_async(view)
  end

  defp unread(user) do
    Notification
    |> Ash.Query.for_read(:feed)
    |> Ash.Query.filter(is_nil(read_at))
    |> Ash.read!(actor: user, tenant: user.site_id, page: [limit: 1])
    |> Map.get(:results)
  end

  defp first_unread_id(user) do
    Notification
    |> Ash.Query.for_read(:feed)
    |> Ash.Query.filter(is_nil(read_at))
    |> Ash.read!(actor: user, tenant: user.site_id, page: [limit: 1])
    |> Map.get(:results)
    |> hd()
    |> Map.get(:id)
  end

  defp create_admin(email) do
    {:ok, user} =
      User
      |> Ash.Changeset.for_create(
        :register_with_password,
        %{email: email, password: @password, password_confirmation: @password},
        authorize?: false
      )
      |> Ash.create()

    UserPermission
    |> Ash.Changeset.for_create(:assign, %{}, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:user_id, user.id)
    |> Ash.Changeset.force_change_attribute(:permission_id, star_permission().id)
    |> Ash.create!(authorize?: false)

    user
  end

  defp star_permission do
    case Permission |> Ash.Query.filter(name == "*") |> Ash.read_one(authorize?: false) do
      {:ok, nil} ->
        Permission
        |> Ash.Changeset.for_create(:create, %{name: "*"}, authorize?: false)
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
