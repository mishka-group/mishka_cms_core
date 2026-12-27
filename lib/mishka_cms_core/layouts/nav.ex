# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Layouts.Nav do
  @moduledoc """
  `on_mount` hook that records, for the admin chrome in `MishkaCmsCore.Layouts`: the current request
  path as `@current_path` (so the sidebar highlights the active item — updates on live navigation
  too) and `@current_user` with its `:permissions` loaded. Attached to every admin page via
  `MishkaCmsCore.ExtensionLiveView`.

  It also puts the page in the language its admin reads the dashboard in —
  `MishkaCmsCore.Runtime.Languages.admin/1`, chosen in the topbar's user menu — as Gettext's locale
  and as `@admin_language`, with the choices the menu offers as `@admin_languages`. And it names the page's
  `@footer_credit`: the name and address of the extension that owns the page, or `nil` on the core's
  own (`MishkaCmsCore.Sidebar.credit/1`); `@footer_shown` is `false` for an extension that draws no such line (`MishkaCmsCore.Sidebar.footer?/1`).

  And it tells the page's times on the clock of its admin's site
  (`MishkaCmsCore.Runtime.TimeZones.put_site/1`), the Global one for a master;
  `MishkaCmsCore.Accounts.AdminSite` puts a master's page on the clock of the site they picked.

  The language menu follows the site's languages live: the hook listens on
  `MishkaCmsCore.Runtime.Languages.topic/0` and reads `@admin_languages` again when the page's site,
  or the global lists, change. When the language the page reads in is no longer among them, the page
  is loaded again at its address, and `MishkaCmsCore.Runtime.LocaleRouting.admin_session/1` reads it
  in the site's first language, since `<html lang dir>` is drawn once per load. Each reading emits
  `[:mishka_cms, :admin_languages, :refreshed]` from the page's own process, with the `count` of
  choices as its measurement and the page's `view` and the `languages` as its metadata.

  The page hears `{:site_languages_changed, site_id}` too, after the menu, when its `handle_info/2` has a
  clause for it; a page with no such clause, or none at all, stays as it is. The message is of any
  site, or of every site when `site_id` is `nil`, so a page that shows one site's languages looks at it.

  The sidebar follows its settings live: the hook subscribes to `MishkaCmsCore.Sidebar.changed/1` for
  the menu its viewer is shown and raises `@sidebar_version`, which `MishkaCmsCore.Layouts.sidebar/1`
  redraws on. Changes that arrive together are drawn once. Each redraw emits
  `[:mishka_cms, :sidebar, :redrawn]` from the page's own process as it raises `@sidebar_version`,
  with the new `version` as its measurement and the page's `view` as its metadata, so whatever asks
  the page after that event is answered with the redrawn sidebar.

  It keeps `@sidebar_counts`, the numbers entries show (`MishkaCmsCore.Sidebar.Counts`) for the
  viewer's site (`MishkaCmsCore.Sidebar.counts/1`, a master on All sites reads the sum, and an entry's
  `count_permissions` say who reads its number): read from memory when
  the page opens, then read again on each count the page hears.

  It keeps `@topbar_items`, what extensions add to the top bar on the `"topbar:items"` event
  (`MishkaCmsCore.Layouts.TopbarItems`): collected when the page opens and again only when its path
  changes, so a patch that keeps the path, and every render, calls no plugin. `@topbar_site` is the
  site the request resolved to, handed to those items. `@topbar_section` is the page's heading on a
  phone (`MishkaCmsCore.Sidebar.section/1`), read with them, and `@topbar_menu` the pages of its
  section when its top entry sets `phone_menu` (`MishkaCmsCore.Sidebar.section_menu/2`), read again
  when the sidebar is redrawn.

  `@topbar_placeholder` is the search box's placeholder an extension gave on the `"topbar:search"`
  event (`MishkaCmsCore.Layouts.TopbarSearch.placeholder/1`), read with them.

  It keeps `@topbar_bands`, what extensions draw full width under the top bar on the `"topbar:bands"`
  event (`MishkaCmsCore.Layouts.TopbarBands`), collected with the items, and `@topbar_status`, the
  status lines of the top bar's chip on `"topbar:status"` (`MishkaCmsCore.Layouts.TopbarStatus`).

  It keeps `@sidebar_status`, the lines of the sidebar's status card on the `"sidebar:status"` event
  (`MishkaCmsCore.Layouts.SidebarStatus`), and `@sidebar_status_card`, the card made of them on the
  `"sidebar:status:card"` event, both collected with the top bar's items and again when a part calls `SidebarStatus.changed/1` for the viewer's site; the changes that
  arrive together are collected once, and each collection emits
  `[:mishka_cms, :sidebar_status, :refreshed]` from the page's own process. `@sidebar_status_now` is
  the time the card counts "Checked 1 min ago" to: set with each collection and moved on once a
  minute while the card says all is well, which reads nothing.

  It keeps `@topbar_needs`, the bell's "What needs you" items on the `"topbar:needs"` event
  (`MishkaCmsCore.Layouts.TopbarNeeds`), collected with the top bar's items and again when an
  extension calls `TopbarNeeds.changed/1` for the viewer's site. The changes that arrive together
  are collected once, and each collection emits `[:mishka_cms, :topbar_needs, :refreshed]` from the
  page's own process. The bell's unread notifications are `MishkaCmsCore.Notify.LiveHooks`'s.

  The needs, the status card and the sidebar's numbers are about the site the viewer looks at and
  not about the page: their plugins get `current_user` as `MishkaCmsCore.Accounts.AdminSite.as_chosen/1`
  has them, the picked site's admin for a master with a site picked, so a page that does not follow
  the pick (the dashboard, the inbox) says what every other page does. The top bar's own events
  (`"topbar:items"`, `"topbar:bands"`, `"topbar:status"`, `"topbar:search"`) get the page's user.

  Loading the permissions here rather than where they are used matters: `MishkaCmsCore.Sidebar` asks
  whether the viewer may see each nav entry, once per entry, through `AccessPermissions.match?/3`,
  which loads an unloaded actor — so without this the chrome would issue a query on every render.
  """
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, put_private: 3, redirect: 2]
  import Phoenix.Component, only: [assign: 2, assign: 3]

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Layouts.{TopbarBands, TopbarItems, TopbarNeeds, TopbarSearch}
  alias MishkaCmsCore.Layouts.{SidebarStatus, TopbarStatus}
  alias MishkaCmsCore.Runtime.{Languages, TimeZones}
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Counts

  @sidebar_refresh_ms 50
  @needs_refresh_ms 50
  @redrawn [:mishka_cms, :sidebar, :redrawn]
  @needs_refreshed [:mishka_cms, :topbar_needs, :refreshed]
  @status_refresh_ms 50
  @status_refreshed [:mishka_cms, :sidebar_status, :refreshed]
  @status_tick_ms 60_000
  @languages_refreshed [:mishka_cms, :admin_languages, :refreshed]

  def on_mount(:default, _params, session, socket) do
    language = Languages.admin(session)
    :ok = Languages.speak(language)
    :ok = socket.assigns[:current_user] |> clock_site() |> TimeZones.put_site()

    # Every admin page renders through the compiled admin stylesheet and the Manrope/Space Grotesk/
    # Newsreader web fonts. Set here — the hook attached to every admin LiveView — so a FRESH load of
    # any admin page ships them, not only one navigated to from a page that happens to set them.
    #
    # Two assigns rather than one: the editor's canvas wants the fonts and NOT the stylesheet, because
    # it renders a site's document with its own chrome drawn in inline styles.

    socket =
      socket
      # `code_editor` publishes WHERE CodeMirror lives and downloads none of it — a meta tag of sixty
      # bytes that `assets/js/pb_code_editor.js` reads the first time a code box appears. Set for
      # every admin page rather than page by page, because the alternative is that adding a code
      # field to a form silently gives you a plain textarea and no clue why. `content_editor` does
      # the same for the rich-text editor's bundle, which `assets/js/pb_content_editor.js` reads.
      |> assign(
        admin_css: true,
        admin_fonts: true,
        code_editor: true,
        content_editor: true,
        # THE ADMIN LOADS THE ADMIN'S JAVASCRIPT. It used to load the SITE's — the bundle the runtime
        # compiler builds for whichever site the request resolved to — and got the dashboard's own
        # hooks only because that bundle was built from `app.js` and therefore contained everything.
        # Now that a site's bundle carries only a site's hooks, the two have to be told apart: the
        # admin takes `app.js`, and the site bundle it has no use for is suppressed.
        standalone_assets: true,
        suppress_site_js: true
      )
      |> assign(:current_user, with_permissions(socket.assigns[:current_user]))
      |> assign(
        admin_language: language,
        admin_languages:
          Languages.admin_choices(site_id(session),
            master: AdminSite.master?(socket.assigns[:current_user])
          ),
        footer_credit: Sidebar.credit(socket.view),
        footer_shown: Sidebar.footer?(socket.view)
      )

    site = session["current_site"]

    {:cont,
     socket
     |> attach_hook(:current_path, :handle_params, fn _params, uri, socket ->
       %URI{path: path, query: query} = URI.parse(uri)
       {:cont, socket |> at_path(path, site) |> assign(:current_query, query)}
     end)
     |> follow_sidebar()
     |> follow_needs()
     |> follow_status()
     |> follow_languages(site_id(session))}
  end

  defp clock_site(%{site_id: site_id}), do: site_id
  defp clock_site(_nobody), do: nil

  defp follow_languages(socket, site_id) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Languages.topic())

      socket
      |> put_private(:admin_site_id, site_id)
      |> attach_hook(:admin_languages, :handle_info, &languages_message/2)
    else
      socket
    end
  end

  defp languages_message({:site_languages_changed, changed}, socket) do
    site_id = socket.private[:admin_site_id]

    new_socket =
      if changed in [nil, site_id], do: reread_languages(socket, site_id), else: socket

    {:halt, told(new_socket, {:site_languages_changed, changed})}
  end

  defp languages_message(_message, socket), do: {:cont, socket}

  # `:cont` would hand the message to any page with a `handle_info/2`, and one whose clauses are all
  # for its own messages would crash on it. So the page is asked here, and only its having no clause
  # is let pass.
  defp told(%{redirected: nil, view: view} = socket, message) do
    if function_exported?(view, :handle_info, 2), do: heard(view, message, socket), else: socket
  end

  defp told(leaving, _message), do: leaving

  defp heard(view, message, socket) do
    {:noreply, new_socket} = view.handle_info(message, socket)
    new_socket
  rescue
    error in FunctionClauseError ->
      case error do
        %{module: ^view, function: :handle_info, arity: 2} -> socket
        _another -> reraise error, __STACKTRACE__
      end
  end

  defp reread_languages(socket, site_id) do
    choices =
      Languages.admin_choices(site_id,
        master: AdminSite.master?(socket.assigns[:current_user])
      )

    :telemetry.execute(@languages_refreshed, %{count: length(choices)}, %{
      view: socket.view,
      languages: choices
    })

    if socket.assigns[:admin_language] in choices,
      do: assign(socket, :admin_languages, choices),
      else: redirect(socket, to: here(socket.assigns))
  end

  defp here(%{current_path: "/" <> _rest = path, current_query: query})
       when is_binary(query) and query != "",
       do: path <> "?" <> query

  defp here(%{current_path: "/" <> _rest = path}), do: path
  defp here(_assigns), do: "/admin/dashboard"

  defp at_path(%{assigns: %{current_path: path, topbar_items: _items}} = socket, path, _site),
    do: socket

  defp at_path(socket, path, site) do
    context = %{
      current_user: socket.assigns[:current_user],
      current_site: site,
      current_path: path,
      view: socket.view
    }

    viewer = %{context | current_user: viewer(socket)}
    status = SidebarStatus.collect(viewer)
    section = Sidebar.section(path)

    assign(socket,
      current_path: path,
      topbar_items: TopbarItems.collect(context),
      topbar_bands: TopbarBands.collect(context),
      topbar_status: TopbarStatus.collect(context),
      topbar_placeholder: TopbarSearch.placeholder(context),
      topbar_needs: TopbarNeeds.collect(viewer),
      sidebar_status: status,
      sidebar_status_card: SidebarStatus.card(status, viewer),
      sidebar_status_now: DateTime.utc_now(),
      topbar_site: site,
      topbar_section: section,
      topbar_menu: Sidebar.section_menu(socket.assigns[:current_user], section.menu),
      sidebar_counts: viewer_counts(socket)
    )
  end

  defp follow_needs(socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, TopbarNeeds.topic())
      attach_hook(socket, :topbar_needs, :handle_info, &needs_message/2)
    else
      socket
    end
  end

  defp needs_message({:topbar_needs_changed, site_id}, socket) do
    cond do
      not TopbarNeeds.concerns?(viewer(socket), site_id) ->
        {:halt, socket}

      socket.private[:needs_refresh_pending] ->
        {:halt, socket}

      true ->
        Process.send_after(self(), :topbar_needs_refresh, @needs_refresh_ms)
        {:halt, put_private(socket, :needs_refresh_pending, true)}
    end
  end

  defp needs_message(:topbar_needs_refresh, socket) do
    needs = socket |> viewer_context() |> TopbarNeeds.collect()

    :telemetry.execute(@needs_refreshed, %{total: TopbarNeeds.total(needs)}, %{view: socket.view})

    new_socket =
      socket
      |> put_private(:needs_refresh_pending, false)
      |> assign(:topbar_needs, needs)

    {:halt, new_socket}
  end

  defp needs_message(_message, socket), do: {:cont, socket}

  defp follow_status(socket) do
    if connected?(socket) and SidebarStatus.enabled?() do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, SidebarStatus.topic())
      Process.send_after(self(), :sidebar_status_tick, @status_tick_ms)
      attach_hook(socket, :sidebar_status, :handle_info, &status_message/2)
    else
      socket
    end
  end

  defp status_message({:sidebar_status_changed, site_id}, socket) do
    cond do
      not SidebarStatus.concerns?(viewer(socket), site_id) ->
        {:halt, socket}

      socket.private[:status_refresh_pending] ->
        {:halt, socket}

      true ->
        Process.send_after(self(), :sidebar_status_refresh, @status_refresh_ms)
        {:halt, put_private(socket, :status_refresh_pending, true)}
    end
  end

  defp status_message(:sidebar_status_refresh, socket) do
    context = viewer_context(socket)
    lines = SidebarStatus.collect(context)

    :telemetry.execute(@status_refreshed, %{lines: length(lines)}, %{view: socket.view})

    new_socket =
      socket
      |> put_private(:status_refresh_pending, false)
      |> assign(
        sidebar_status: lines,
        sidebar_status_card: SidebarStatus.card(lines, context),
        sidebar_status_now: DateTime.utc_now()
      )

    {:halt, new_socket}
  end

  defp status_message(:sidebar_status_tick, socket) do
    Process.send_after(self(), :sidebar_status_tick, @status_tick_ms)

    case socket.assigns[:sidebar_status] do
      [%{level: :ok}] -> {:halt, assign(socket, :sidebar_status_now, DateTime.utc_now())}
      _other -> {:halt, socket}
    end
  end

  defp status_message(_message, socket), do: {:cont, socket}

  defp viewer_counts(socket), do: socket |> viewer() |> Sidebar.counts()

  # What is not the page's own is asked for the site its viewer looks at, on every page alike.
  defp viewer(socket), do: AdminSite.as_chosen(socket.assigns[:current_user])

  defp viewer_context(socket) do
    %{
      current_user: viewer(socket),
      current_site: socket.assigns[:topbar_site],
      current_path: socket.assigns[:current_path],
      view: socket.view
    }
  end

  defp follow_sidebar(socket) do
    socket = assign(socket, sidebar_version: 0, sidebar_counts: viewer_counts(socket))

    if connected?(socket) do
      Sidebar.subscribe(socket.assigns[:current_user])
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Counts.topic())
      attach_hook(socket, :sidebar_changed, :handle_info, &sidebar_message/2)
    else
      socket
    end
  end

  defp sidebar_message({:sidebar_changed, _site_id}, socket) do
    if socket.private[:sidebar_refresh_pending] do
      {:halt, socket}
    else
      Process.send_after(self(), :sidebar_refresh, @sidebar_refresh_ms)
      {:halt, put_private(socket, :sidebar_refresh_pending, true)}
    end
  end

  defp sidebar_message(:sidebar_refresh, socket) do
    version = socket.assigns.sidebar_version + 1
    :telemetry.execute(@redrawn, %{version: version}, %{view: socket.view})

    section = socket.assigns[:topbar_section] || %{menu: nil}

    new_socket =
      socket
      |> put_private(:sidebar_refresh_pending, false)
      |> assign(
        sidebar_version: version,
        topbar_menu: Sidebar.section_menu(socket.assigns[:current_user], section.menu)
      )

    {:halt, new_socket}
  end

  defp sidebar_message(message, socket)
       when elem(message, 0) == :sidebar_count and tuple_size(message) in [4, 5] do
    {:halt, assign(socket, :sidebar_counts, viewer_counts(socket))}
  end

  defp sidebar_message(_message, socket), do: {:cont, socket}

  defp site_id(%{"current_site" => %{id: id}}), do: id
  defp site_id(_session), do: nil

  defp with_permissions(nil), do: nil

  defp with_permissions(user) do
    if Ash.Resource.loaded?(user, :permissions),
      do: user,
      else: Ash.load!(user, [permissions: [:name]], actor: user)
  end
end
