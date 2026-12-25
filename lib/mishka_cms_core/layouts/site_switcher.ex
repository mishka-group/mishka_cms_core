# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Layouts.SiteSwitcher do
  @moduledoc """
  The master's site switcher in the admin top bar, on every admin page: a button with a globe, the
  picked site's name (or "All sites") and a chevron, and under it a panel with a search over the
  active sites, an **All sites** row, the picked site's row and the other sites a page at a time
  (their name and their host).

  `MishkaCmsCore.Layouts.topbar/1` draws it for a master (`MishkaCmsCore.Accounts.AdminSite.master?/1`)
  and never for a site user; with fewer than two active sites it draws nothing, since there is
  nothing to pick. The sites come from `MishkaCmsCore.Runtime.States.SiteState` and the pick from
  `AdminSite.chosen/1` (or the page's `@admin_site`), so it runs no query.

  ## Pages and search

  The panel opens with the first 10 sites by name (`per_page/0`). **Show more** adds the next
  page under them (a LiveView stream, so the rows already drawn are not sent again) until no site is
  left, and then the button goes. The search box (debounced) asks the server for the sites whose
  name or host holds what was typed, ignoring case, and pages its answer the same way; with none it
  says so. The **All sites** row and the picked site's row stay at the top whatever the page or the
  search, and the picked site is never listed twice.

  A row closes the panel (`Phoenix.LiveView.JS`, as a press elsewhere and Escape do) and sends
  `"pick"` here, which keeps the pick (`AdminSite.keep/2`). A page that follows the pick (it
  mounted `AdminSite`, or a hook of its own that assigns `:admin_site`) is handed the pick as the
  message its other pages hear, `{:admin_site_chosen, chosen}`, and its hook decides where it goes;
  any other page mounts again where it is, its query kept (`AdminSite.here/1`, `push_navigate/2`,
  `replace: true`). Either way it is a
  live navigation, never a reload of the browser's page.

  On a phone it is a 44 px globe whose name the screen reader says, and its panel hangs under the
  whole top bar, 12 px from each edge of the screen.

  ## What an extension adds to the rows

  The rows are asked on the `"topbar:sites"` mishka_installer event (`event/0`), as the top bar's
  items are on `"topbar:items"`, once for each page the switcher draws: the first page with the
  picked site's row when it opens, then each page Show more or the search loads. A plugin is handed

      %{
        sites: [%{id: id, name: name, host: host, sub: host, count: nil}],
        all: %{count: nil},
        current_user: user,
        current_path: "/admin/dashboard/..."
      }

  where `sites` is that page's rows only, and answers `{:reply, %{data | sites: sites}}` with any
  site's `sub` (the line under its name) or `count` (a number at the end of its row) changed. The
  All sites row shows `all.count` when a plugin sets it (the total over every site, not only the
  page); without it, and only while the first page holds every site, the sum of the rows' counts.
  It is asked on every page, and again when a number of the menu moves
  (`MishkaCmsCore.Sidebar.Counts`), so a count read from there is live. A plugin reads what it
  needs from memory or from the user it is handed, never with a query, and decorates whichever
  rows it is handed. A plugin that raises is logged by mishka_installer and the rows are drawn as
  the core has them.

  ## What an extension adds to the search

  Before it pages a search, the switcher asks the `"topbar:sites:search"` event (`search_event/0`)
  once for what was typed. A plugin is handed

      %{
        query: "what was typed",
        site_ids: [],
        current_user: user,
        current_path: "/admin/dashboard/..."
      }

  and answers `{:reply, %{data | site_ids: site_ids ++ ids}}` with the ids of the sites it matches
  on what only it knows (a store's own line for each site, say). The search then lists the active
  sites whose name or host holds the query **or** whose id a plugin answered, by name and a page at
  a time like any search, each row still decorated on `"topbar:sites"`. The answer is kept for that
  query, so Show more does not ask again; it is asked again when the user, the page or the pick
  changes. As with the rows, a plugin reads from memory or the user, never with a query, and an
  id that is not an active site is left out.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [icon: 1]

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.JS

  @event "topbar:sites"
  @search_event "topbar:sites:search"
  @per_page 10

  @typedoc "A row of the switcher: an active site, with what extensions added on `event/0`."
  @type site :: %{
          id: String.t(),
          name: String.t(),
          host: String.t() | nil,
          sub: String.t() | nil,
          count: non_neg_integer() | nil
        }

  @typedoc """
  A page of rows (`page/5`): `pinned` is the picked site's row (none for All sites), `sites` the
  page after it, `more?` whether a site is left after it, `found?` whether any site holds the query
  and `total` the number of active sites.
  """
  @type page :: %{
          pinned: [site()],
          sites: [site()],
          more?: boolean(),
          found?: boolean(),
          total: non_neg_integer()
        }

  @doc "The mishka_installer event extensions add to the switcher's rows on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The mishka_installer event extensions add the sites they match to a search on."
  @spec search_event() :: String.t()
  def search_event, do: @search_event

  @doc """
  The ids of the sites the plugins of `search_event/0` match on `query` for `user` on `path`, none
  for an empty query.
  """
  @spec search_ids(String.t(), map() | nil, String.t() | nil) :: MapSet.t(String.t())
  def search_ids(query, user, path) do
    case String.trim(query) do
      "" -> MapSet.new()
      trimmed -> ask_search(trimmed, user, path)
    end
  end

  defp ask_search(query, user, path) do
    data = %{query: query, site_ids: [], current_user: user, current_path: path}

    case Hook.call(@search_event, data) do
      %{site_ids: ids} when is_list(ids) -> ids |> Enum.filter(&is_binary/1) |> MapSet.new()
      _nothing -> MapSet.new()
    end
  end

  @doc "How many sites a page of the switcher holds."
  @spec per_page() :: pos_integer()
  def per_page, do: @per_page

  @doc """
  The `limit` active sites after the first `offset`, by name, whose name or host holds `query`
  (ignoring case; every site for an empty one) or whose id is in `ids` (`search_ids/3`), leaving
  out `chosen`, which comes back as `pinned`
  whatever the query. Read from `SiteState`, so it runs no query; the rows are the core's, before
  `decorate/3`.
  """
  @spec page(String.t(), String.t() | nil, non_neg_integer(), pos_integer(), MapSet.t(String.t())) ::
          page()
  def page(query, chosen, offset, limit, ids \\ MapSet.new()) do
    needle = query |> String.trim() |> String.downcase()
    active = SiteState.get_active_sites()
    {pinned, others} = Enum.split_with(active, &(&1.id == chosen))

    {sites, rest} =
      others
      |> Enum.filter(&holds?(&1, needle, ids))
      |> MishkaCmsCore.Localized.sort_by(&to_string(&1.name))
      |> Enum.drop(offset)
      |> Enum.split(limit)

    %{
      pinned: Enum.map(pinned, &entry/1),
      sites: Enum.map(sites, &entry/1),
      more?: rest != [],
      found?: sites != [] or offset > 0 or Enum.any?(pinned, &holds?(&1, needle, ids)),
      total: length(active)
    }
  end

  defp holds?(_site, "", _ids), do: true

  defp holds?(site, needle, ids),
    do:
      MapSet.member?(ids, site.id) or
        String.contains?(String.downcase("#{site.name} #{site.host}"), needle)

  defp entry(site),
    do: %{id: site.id, name: site.name, host: site.host, sub: site.host, count: nil}

  @doc """
  `rows` with what the plugins of `event/0` added for `user` on `path`, and the All sites count a
  plugin set (`nil` when none did).
  """
  @spec decorate([site()], map() | nil, String.t() | nil) :: {[site()], non_neg_integer() | nil}
  def decorate([], _user, _path), do: {[], nil}

  def decorate(rows, user, path) do
    data = %{sites: rows, all: %{count: nil}, current_user: user, current_path: path}

    case Hook.call(@event, data) do
      %{sites: answered} = answer when is_list(answered) ->
        {Enum.filter(answered, &row?/1), all_count(answer)}

      _nothing ->
        {rows, nil}
    end
  end

  defp row?(%{id: id, name: name}) when is_binary(id) and is_binary(name), do: true
  defp row?(_other), do: false

  defp all_count(%{all: %{count: count}}) when is_integer(count), do: count
  defp all_count(_answer), do: nil

  @impl true
  def mount(socket) do
    new_socket =
      socket
      |> stream_configure(:sites, dom_id: &"admin-site-switcher-site-#{&1.id}")
      |> assign(query: "", ids: MapSet.new(), loaded: 0, shown_for: nil)

    {:ok, new_socket}
  end

  @impl true
  def update(%{current_user: user} = assigns, socket) do
    chosen = assigns[:admin_site] || AdminSite.chosen(user)
    shown_for = {user, assigns[:current_path], chosen, assigns[:counts]}

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:chosen, chosen)
      |> show(shown_for)

    {:ok, new_socket}
  end

  defp show(%{assigns: %{shown_for: shown_for}} = socket, shown_for), do: socket

  defp show(%{assigns: assigns} = socket, shown_for) do
    ids = search_ids(assigns.query, assigns.current_user, assigns[:current_path])
    page = page(assigns.query, assigns.chosen, 0, max(assigns.loaded, @per_page), ids)

    {rows, all_count} =
      decorate(page.pinned ++ page.sites, assigns.current_user, assigns[:current_path])

    {pinned, sites} = Enum.split_with(rows, &(&1.id == assigns.chosen))

    socket
    |> assign(shown_for: shown_for, pinned: pinned, total: page.total, ids: ids)
    |> assign(all_count: all_count || first_page_sum(assigns.query, page, rows))
    |> list(page, sites, 0)
  end

  defp first_page_sum("", %{more?: false}, rows), do: total(rows)
  defp first_page_sum(_query, _page, _rows), do: nil

  defp list(socket, page, sites, offset) do
    socket
    |> assign(loaded: offset + length(page.sites), more?: page.more?, found?: page.found?)
    |> stream(:sites, sites, reset: offset == 0)
  end

  defp load(%{assigns: assigns} = socket, offset) do
    page = page(assigns.query, assigns.chosen, offset, @per_page, assigns.ids)
    {sites, _all_count} = decorate(page.sites, assigns.current_user, assigns[:current_path])
    list(socket, page, sites, offset)
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    new_socket =
      socket
      |> assign(:query, query)
      |> assign(
        :ids,
        search_ids(query, socket.assigns.current_user, socket.assigns[:current_path])
      )
      |> load(0)

    {:noreply, new_socket}
  end

  def handle_event("more", _params, socket) do
    new_socket = load(socket, socket.assigns.loaded)
    {:noreply, new_socket}
  end

  def handle_event("pick", %{"site" => chosen}, %{assigns: %{chosen: chosen}} = socket),
    do: {:noreply, socket}

  def handle_event("pick", %{"site" => chosen}, socket) do
    new_socket =
      case AdminSite.keep(socket.assigns.current_user, chosen) do
        :ok -> go(socket, chosen)
        {:error, :refused} -> socket
      end

    {:noreply, new_socket}
  end

  defp go(%{assigns: %{admin_site: following}} = socket, chosen) when is_binary(following) do
    send(self(), {:admin_site_chosen, chosen})
    socket
  end

  defp go(socket, _chosen),
    do: push_navigate(socket, to: AdminSite.here(socket.assigns), replace: true)

  defp name("all", _pinned), do: gettext("All sites")
  defp name(_id, [%{name: name} | _]), do: name
  defp name(_id, _none), do: ""

  defp total(sites) do
    case for(%{count: count} when is_integer(count) <- sites, do: count) do
      [] -> nil
      counts -> Enum.sum(counts)
    end
  end

  @impl true
  def render(%{total: total} = assigns) when total > 1 do
    assigns = assign(assigns, panel: "#{assigns.id}-panel", all: AdminSite.all())

    ~H"""
    <div
      id={@id}
      data-testid="site-switcher"
      class="relative"
      phx-click-away={JS.hide(to: "#" <> @panel)}
      phx-window-keydown={JS.hide(to: "#" <> @panel)}
      phx-key="escape"
    >
      <button
        type="button"
        data-testid="site-switcher-button"
        aria-haspopup="listbox"
        phx-click={JS.toggle(to: "#" <> @panel) |> JS.focus(to: "#" <> @id <> "-query")}
        aria-label={gettext("Site: {$name}", name: name(@chosen, @pinned))}
        class="flex h-[39px] items-center gap-[9px] rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-bold text-[#17161a] pointer-coarse:h-11 max-[640px]:size-11 max-[640px]:justify-center max-[640px]:gap-1 max-[640px]:px-0 max-[560px]:size-10!"
      >
        <svg
          width="15"
          height="15"
          viewBox="0 0 24 24"
          aria-hidden="true"
          class="flex-none fill-none stroke-[#5b57d6] stroke-[1.7] [stroke-linecap:round] [stroke-linejoin:round]"
        >
          <path d="M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18">
          </path>
        </svg>
        <span data-testid="site-switcher-name" class="max-[640px]:hidden">
          {name(@chosen, @pinned)}
        </span>
        <.icon name="hero-chevron-down" class="size-3 flex-none text-[#5c5a54] max-[640px]:hidden" />
      </button>

      <div
        id={@panel}
        data-testid="site-switcher-panel"
        class="hidden absolute end-0 top-[46px] min-[641px]:pointer-coarse:top-[50px] z-50 w-[290px] max-w-[calc(100vw-24px)] rounded-[14px] border border-[#ecebe6] bg-white p-2 shadow-[0_14px_34px_rgba(30,28,24,0.14)] max-[640px]:fixed max-[640px]:inset-x-3 max-[640px]:top-[62px] max-[640px]:w-auto max-[640px]:max-w-none"
      >
        <div class="px-2 pb-2 pt-1.5 text-[12px] font-semibold leading-normal text-[#6f6d68]">
          {gettext(
            "A master sees every site and picks one or all of them. A site admin sees only their own site and has no switcher."
          )}
        </div>

        <form
          id={@id <> "-search"}
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
          class="mb-1.5 px-1"
        >
          <input
            id={@id <> "-query"}
            type="search"
            name="query"
            value={@query}
            dir="auto"
            autocomplete="off"
            data-testid="site-switcher-search"
            placeholder={gettext("Search sites")}
            phx-debounce="150"
            class="h-9 w-full rounded-[10px] border border-[#ecebe6] bg-[#f7f6f3] px-3 text-[12.5px] font-medium text-[#1b1a18] outline-none focus:border-[#c3c1f0] pointer-coarse:h-11 max-[640px]:h-11 max-[640px]:text-[16px]"
          />
        </form>

        <div data-testid="site-switcher-list" role="listbox" class="max-h-[320px] overflow-y-auto">
          <.row
            testid="site-switcher-all"
            pick={pick(@all, @myself, @panel)}
            chosen={@chosen == @all}
            name={gettext("All sites")}
            sub={
              gettext(
                ".input {$count :number}\n.match $count\none {{{$count} site, seen as master}}\n* {{{$count} sites, seen as master}}",
                count: @total
              )
            }
            count={@all_count}
          />
          <.row
            :for={site <- @pinned}
            testid={"site-switcher-site-#{site.id}"}
            pick={pick(site.id, @myself, @panel)}
            chosen
            name={site.name}
            sub={site[:sub]}
            count={site[:count]}
          />
          <div id={@id <> "-rows"} phx-update="stream">
            <.row
              :for={{dom_id, site} <- @streams.sites}
              id={dom_id}
              testid={"site-switcher-site-#{site.id}"}
              pick={pick(site.id, @myself, @panel)}
              chosen={false}
              name={site.name}
              sub={site[:sub]}
              count={site[:count]}
            />
          </div>
          <p
            :if={!@found?}
            data-testid="site-switcher-empty"
            class="px-3 py-4 text-center text-[12.5px] font-semibold text-[#6f6d68]"
          >
            {gettext("No site matches")}
          </p>
          <button
            :if={@more?}
            type="button"
            data-testid="site-switcher-more"
            phx-click={JS.push("more", target: @myself)}
            class="mt-1 flex w-full items-center justify-center rounded-[10px] border-0 bg-transparent px-2.5 py-2 text-[12.5px] font-bold text-[#5b57d6] hover:bg-[#f7f6f3] pointer-coarse:min-h-11 max-[640px]:min-h-11"
          >
            {gettext("Show more")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  def render(assigns), do: ~H"<div id={@id} hidden></div>"

  defp pick(chosen, target, panel),
    do: "pick" |> JS.push(value: %{site: chosen}, target: target) |> JS.hide(to: "#" <> panel)

  attr :id, :string, default: nil
  attr :testid, :string, required: true
  attr :pick, JS, required: true
  attr :chosen, :boolean, required: true
  attr :name, :string, required: true
  attr :sub, :string, default: nil
  attr :count, :integer, default: nil

  defp row(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      role="option"
      phx-click={@pick}
      data-testid={@testid}
      aria-selected={to_string(@chosen)}
      class={[
        "flex w-full items-center gap-2.5 rounded-[10px] border-0 px-2.5 py-2 text-start pointer-coarse:min-h-11 max-[640px]:min-h-11",
        (@chosen && "bg-[#f2f1fc]") || "bg-transparent hover:bg-[#f7f6f3]"
      ]}
    >
      <span class={[
        "size-2 flex-none rounded-full",
        (@chosen && "bg-[#5b57d6]") || "bg-[#cfcdc6]"
      ]}></span>
      <span class="min-w-0 flex-1">
        <span class="block text-[12.5px] font-bold text-[#17161a]">{@name}</span>
        <span :if={@sub} class="block truncate text-[13px] font-medium text-[#6f6d68]">{@sub}</span>
      </span>
      <span
        :if={@count}
        data-testid={@testid <> "-count"}
        class="font-mono text-[12.5px] text-[#5c5a54]"
      >
        {@count}
      </span>
    </button>
    """
  end
end
