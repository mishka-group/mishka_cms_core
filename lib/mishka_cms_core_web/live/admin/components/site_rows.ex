# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.SiteRows do
  @moduledoc """
  What each site has, one row a site: the site's name and address, its values, where each value
  comes from, and what is wrong there. It is how an admin page shows a master on **All sites**
  (`MishkaCmsCore.Accounts.AdminSite`) something that exists once for each site, such as a setting, a
  limit or a switch, where it would otherwise ask them to pick a site first.

  The list has a search, ten sites a page with **Show more**, and, given `own`, a switch for the
  sites with a value of their own. The sites come from `MishkaCmsCore.Runtime.States.SiteState`, so
  they cost no query; `read` is asked once for a page of them, in the background
  (`MishkaGervaz.Messages.start_read/3`), so what a page costs does not grow with the sites. It is no
  gervaz table: its rows are the sites in memory, a site with nothing stored included, and no
  records of a resource.

      <.live_component
        module={SiteRows}
        id="limits-sites"
        current_user={@current_user}
        read={&MyExtension.Limits.rows/1}
        own={&MyExtension.Limits.sites_with_own/0}
        reset={&MyPage.reset(@current_user, &1, &2)}
      />

  ## Attributes

    * `id` — the component's; a row is `<id>-site-<site id>`.
    * `current_user` — whose list it is. A master on All sites gets every site, a master with a site
      picked and a site's admin that one alone, and nobody gets none, whatever else the page hands
      over.
    * `read` — `([site] -> {:ok, %{site_id => row}} | {:error, reason})`, the rows of the sites given
      (`t:site/0`). One query for all of them, never one for each. A site left out has an empty row.
    * `subject` (optional) — any term that names what is listed. Another one starts the list over; a
      page that is only drawn again leaves it as it is.
    * `among` (optional) — `(-> Enumerable.t())`, the ids of the only sites to list and to count, in
      one read. It narrows what `current_user` gets and never widens it.
    * `own` (optional) — `(-> Enumerable.t())`, the ids of the sites with a value of their own, in one
      read. With it the list says how many there are and can show them alone.
    * `own_label` (optional) — the words on that switch, and `counted` — `(sites, own -> sentence)`, the
      line that counts, `own` being `nil` without `own`.
    * `reset` (optional) — `(site_id, key -> answer)`, which takes a site's own value away, and `act` —
      `(site_id, key -> answer)`, which does what a button of a row says. An answer is `:ok`,
      `{:ok, sentence}` or `{:error, sentence}`, and the sentence is shown above the rows. Both run in
      the page's process, so they may also message the page.

  ## A row

  `%{values: [value], actions: [action], problems: [sentence], note: sentence}`, each optional. `note`
  is one quiet sentence, for a row with nothing else to say.

  A value is a map (`t:value/0`):

    * `key`, `label`, `text` — its key for `reset`, its name and what it says, drawn whole. A secret's
      text is "Set" or "Not set"; the list has no other way to show one.
    * `source` (optional) — `:own` (the site's), `:every_site` (the value for every site), `:default`
      (nobody set one) or `:held` (the value for every site holds it, whatever the site says). A plain
      fact has none.
    * `differs?` — whether the site's own value is another than the one it would have without it.
    * `reset?` and `confirm` — whether **Reset** is offered, and the question asked before it.
    * `copy?` — whether a button copies the text, and `patch` or `navigate` — the path its text links to.

  An action is a button of the row (`t:action/0`): `key`, `label`, and with `patch`, `navigate` or `js`
  (a `Phoenix.LiveView.JS`) a link or a command of the browser, as `Phoenix.Component.link/1` names
  them. One with none of them runs the page's `act`. `confirm` is asked first and `tone: :danger` draws
  it red. What a row can do is so up to its site's state; "Change" is an action like another:

      %{key: "change", label: gettext("Change"), patch: "/admin/dashboard/my-extension?site=" <> site.id}

  ## Events

  The page hears none: "search", "more", "own_only", "reset" and "act" are the component's own. A reset
  and an action name a site and a key, and both are checked against the rows drawn here and against
  `current_user` before the page's function is called; the action it runs checks them again.
  `refresh/1` reads the rows drawn so far again, after a broadcast for example. A pressed Reset may
  leave with the value it took away, so the keyboard goes to its row.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [icon: 1]
  import MishkaGervaz.UIAdapters.Tailwind, only: [copy_button: 1]

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.Components.SearchPicker
  alias MishkaGervaz.Messages
  alias Phoenix.LiveView.JS

  @per_page 10

  @typedoc "A site as `read` is given it."
  @type site :: %{
          :id => String.t(),
          :name => String.t(),
          :host => String.t(),
          :active => boolean(),
          optional(atom()) => term()
        }

  @typedoc "One value of a site."
  @type value :: %{
          required(:key) => String.t(),
          required(:label) => String.t(),
          required(:text) => String.t(),
          optional(:source) => :own | :every_site | :default | :held | nil,
          optional(:differs?) => boolean(),
          optional(:reset?) => boolean(),
          optional(:confirm) => String.t() | nil,
          optional(:copy?) => boolean(),
          optional(:patch) => String.t(),
          optional(:navigate) => String.t()
        }

  @typedoc "One button of a site's row."
  @type action :: %{
          required(:key) => String.t(),
          required(:label) => String.t(),
          optional(:patch) => String.t(),
          optional(:navigate) => String.t(),
          optional(:js) => JS.t(),
          optional(:confirm) => String.t() | nil,
          optional(:tone) => :danger | nil
        }

  @typedoc "What the page's `reset` and `act` answer."
  @type answer :: :ok | {:ok, String.t()} | {:error, String.t()}

  @typedoc "What `read` answers for a site."
  @type row :: %{
          optional(:values) => [value()],
          optional(:actions) => [action()],
          optional(:problems) => [String.t()],
          optional(:note) => String.t() | nil
        }

  @doc "How many sites a page of the list holds."
  @spec per_page() :: pos_integer()
  def per_page, do: @per_page

  @doc """
  Reads the rows drawn so far of the list `id` on this page again, its search kept. For the
  LiveView or a component of it; nothing happens while the list is not drawn.
  """
  @spec refresh(String.t()) :: :ok
  def refresh(id), do: send_update(__MODULE__, id: id, refresh: true)

  @doc """
  The sites `user`'s list holds, by name: every site for a master on All sites, a switched-off one
  too; the picked one for a master with a site picked; a site admin's own alone; none for nobody.
  No query.
  """
  @spec sites(map() | nil) :: [site()]
  def sites(%{site_id: site_id}) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, site} -> [site]
      {:error, :not_found} -> []
    end
  end

  def sites(user), do: if(AdminSite.master?(user), do: every_site(), else: [])

  defp every_site, do: %{sort: :name} |> SiteState.stream() |> Enum.to_list()

  @impl true
  def mount(socket) do
    new_socket =
      assign(socket,
        query: "",
        own_only?: false,
        loaded: 0,
        loaded?: false,
        loading?: false,
        more?: false,
        failed?: false,
        counts: nil,
        said: nil,
        offered: %{},
        subject: nil,
        among: nil,
        own: nil,
        own_label: nil,
        counted: nil,
        reset: nil,
        act: nil
      )

    {:ok, new_socket}
  end

  @impl true
  def update(%{refresh: true}, socket) do
    new_socket = load(socket, 0, max(socket.assigns.loaded, @per_page))
    {:ok, new_socket}
  end

  def update(assigns, %{assigns: %{loaded?: loaded?, loading?: loading?}} = socket) do
    same? = Map.get(assigns, :subject) == socket.assigns.subject

    new_socket =
      if same? and (loaded? or loading?),
        do: assign(socket, assigns),
        else: socket |> configure(assigns) |> assign(assigns) |> start_over()

    {:ok, new_socket}
  end

  defp configure(%{assigns: %{streams: %{rows: _drawn}}} = socket, _assigns), do: socket

  defp configure(socket, %{id: id}) do
    socket
    |> stream_configure(:rows, dom_id: &"#{id}-site-#{&1.site.id}")
    |> stream(:rows, [])
  end

  defp start_over(socket) do
    socket
    |> assign(own_only?: false, loaded: 0, said: nil)
    |> load(0, @per_page)
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) when is_binary(query) do
    new_socket =
      case String.trim(query) do
        same when same == socket.assigns.query -> socket
        trimmed -> socket |> assign(query: trimmed, said: nil) |> load(0, @per_page)
      end

    {:noreply, new_socket}
  end

  def handle_event("own_only", _params, %{assigns: %{own: own, own_only?: on?}} = socket)
      when is_function(own, 0) do
    new_socket = socket |> assign(own_only?: !on?, said: nil) |> load(0, @per_page)
    {:noreply, new_socket}
  end

  def handle_event("more", _params, %{assigns: %{more?: true, loaded: loaded}} = socket) do
    new_socket = load(socket, loaded, @per_page)
    {:noreply, new_socket}
  end

  def handle_event(press, %{"site" => site_id, "key" => key}, socket)
      when press in ["reset", "act"] do
    new_socket =
      case offered(socket.assigns, press, site_id, key) do
        {site, label} -> run(socket, press, site, key, label)
        nil -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp offered(%{offered: offered, current_user: user} = assigns, press, site_id, key) do
    with run when is_function(run, 2) <- runs(assigns, press),
         %{^site_id => %{^press => %{^key => label}, site: site}} <- offered,
         true <- Enum.any?(sites(user), &(&1.id == site_id)) do
      {site, label}
    else
      _not_offered -> nil
    end
  end

  defp runs(%{reset: reset}, "reset"), do: reset
  defp runs(%{act: act}, "act"), do: act

  defp run(socket, press, site, key, label) do
    said =
      case runs(socket.assigns, press).(site.id, key) do
        :ok -> {:done, done(press, label, site)}
        {:ok, sentence} -> {:done, sentence}
        {:error, sentence} -> {:refused, sentence}
      end

    socket
    |> assign(:said, said)
    |> load(0, max(socket.assigns.loaded, @per_page))
  end

  defp done("reset", label, site),
    do: gettext("“{$setting}” was reset on {$site}.", setting: label, site: site.name)

  defp done("act", label, site),
    do: gettext("{$site}: “{$action}” is done.", action: label, site: site.name)

  defp load(%{assigns: assigns} = socket, offset, limit) do
    %{query: query, own_only?: own_only?} = assigns
    asks = Map.take(assigns, [:current_user, :read, :among, :own, :query, :own_only?])
    asked = {assigns.subject, query, own_only?, offset}

    socket
    |> assign(loading?: true, failed?: false)
    |> Messages.start_read(:page, fn -> {asked, page(asks, offset, limit)} end)
  end

  defp page(asks, offset, limit) do
    sites = asks.current_user |> sites() |> among(asks.among)
    with_own = asks.own && MapSet.new(asks.own.())
    {:ok, {listed, more?}} = listed(sites, with_own, asks, offset, limit)

    case asks.read.(listed) do
      {:ok, rows} ->
        drawn = Enum.map(listed, &%{id: &1.id, site: &1, row: Map.get(rows, &1.id, %{})})
        {:ok, %{rows: drawn, more?: more?, counts: counts(sites, with_own)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp among(sites, nil), do: sites

  defp among(sites, among) do
    only = MapSet.new(among.())
    Enum.filter(sites, &MapSet.member?(only, &1.id))
  end

  defp listed(sites, with_own, %{query: query, own_only?: own_only?}, offset, limit) do
    sites
    |> Enum.filter(&(not own_only? or MapSet.member?(with_own, &1.id)))
    |> Enum.map(&Map.merge(&1, %{label: &1.name, sub: Idna.display(&1.host)}))
    |> SearchPicker.from_list(query, offset, limit)
  end

  defp counts(sites, nil), do: {length(sites), nil}

  defp counts(sites, with_own),
    do: {length(sites), Enum.count(sites, &MapSet.member?(with_own, &1.id))}

  @impl true
  def handle_async(:page, result, socket) do
    new_socket = socket |> Messages.read_answered(:page) |> answered(result)
    {:noreply, new_socket}
  end

  defp answered({:stale, socket}, _result), do: socket

  defp answered(
         {:fresh, %{assigns: assigns} = socket},
         {:ok, {{subject, query, own_only?, offset}, answer}}
       )
       when subject == assigns.subject and query == assigns.query and
              own_only? == assigns.own_only?,
       do: drawn(socket, offset, answer)

  defp answered({:fresh, socket}, {:ok, _another_ask}), do: socket

  defp answered({:fresh, socket}, {:exit, _reason}),
    do: assign(socket, loading?: false, failed?: true)

  defp drawn(socket, offset, {:ok, %{rows: rows, more?: more?, counts: counts}}) do
    before = if offset == 0, do: %{}, else: socket.assigns.offered

    socket
    |> assign(loaded?: true, loading?: false, more?: more?, counts: counts)
    |> assign(loaded: offset + length(rows), offered: Map.merge(before, offers(rows)))
    |> stream(:rows, rows, reset: offset == 0)
  end

  defp drawn(socket, _offset, {:error, _reason}),
    do: assign(socket, loading?: false, failed?: true)

  defp offers(rows) do
    Map.new(rows, fn %{site: site, row: row} ->
      resets = for %{reset?: true, key: key, label: label} <- values(row), do: {key, label}
      acts = for %{key: key, label: label} = one <- actions(row), runs?(one), do: {key, label}
      {site.id, %{:site => site, "reset" => Map.new(resets), "act" => Map.new(acts)}}
    end)
  end

  defp runs?(action), do: is_nil(action[:js] || action[:patch] || action[:navigate])

  defp values(row), do: Map.get(row, :values, [])
  defp actions(row), do: Map.get(row, :actions, [])
  defp problems(row), do: Map.get(row, :problems, [])

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-role="site-rows">
      <div class="flex flex-wrap items-center gap-2.5">
        <form
          id={@id <> "-search"}
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
          class="relative min-w-[200px] flex-1"
        >
          <.icon
            name="hero-magnifying-glass-mini"
            class="pointer-events-none absolute start-3 top-1/2 size-4 -translate-y-1/2 text-[#a8a49b]"
          />
          <input
            type="search"
            id={@id <> "-query"}
            name="query"
            value={@query}
            dir="auto"
            autocomplete="off"
            placeholder={gettext("Search sites")}
            aria-label={gettext("Search sites")}
            phx-debounce="250"
            class="h-10 w-full rounded-[11px] border border-[#ecebe6] bg-[#f7f6f3] pe-3 ps-9 text-[12.5px] font-medium text-[#1b1a18] outline-none focus:border-[#c3c1f0] max-[640px]:h-11 max-[640px]:text-[16px]"
          />
        </form>
        <button
          :if={is_function(@own, 0)}
          type="button"
          id={@id <> "-own-only"}
          phx-click="own_only"
          phx-target={@myself}
          aria-pressed={to_string(@own_only?)}
          class={[
            "inline-flex h-10 items-center gap-1.5 rounded-[11px] border px-3.5 text-[12.5px] font-semibold max-[640px]:h-11",
            (@own_only? && "border-[#dcdbf5] bg-[#f2f1fc] text-[#4f4bcc]") ||
              "border-[#ecebe6] bg-white text-[#5c5a54] hover:bg-[#f7f6f3]"
          ]}
        >
          <.icon :if={@own_only?} name="hero-check-mini" class="size-4" />
          {@own_label || gettext("Only sites with their own value")}
        </button>
      </div>

      <p
        :if={@counts}
        id={@id <> "-counts"}
        class="mb-0 mt-3 text-[12px] font-medium text-[#6f6d68]"
      >
        {counted(@counted, @counts)}
      </p>

      <p
        :if={@said}
        id={@id <> "-said"}
        role={(elem(@said, 0) == :refused && "alert") || "status"}
        class={[
          "mb-0 mt-3 text-[12.5px] font-semibold",
          (elem(@said, 0) == :refused && "text-[#a5352c]") || "text-[#177a53]"
        ]}
      >
        {elem(@said, 1)}
      </p>

      <div
        id={@id <> "-rows"}
        role="list"
        phx-update="stream"
        class="mt-3 divide-y divide-[#f0efea] overflow-hidden rounded-[13px] border border-[#f0efea] empty:hidden"
      >
        <.site_row
          :for={{dom_id, row} <- @streams.rows}
          id={dom_id}
          site={row.site}
          row={row.row}
          reset?={is_function(@reset, 2)}
          act?={is_function(@act, 2)}
          myself={@myself}
        />
      </div>

      <p
        :if={@loading? and not @loaded?}
        class="mb-0 mt-3 text-[12.5px] font-medium text-[#8a877f]"
      >
        {gettext("Loading…")}
      </p>
      <p
        :if={@failed?}
        id={@id <> "-failed"}
        role="alert"
        class="mb-0 mt-3 text-[12.5px] font-semibold text-[#a5352c]"
      >
        {gettext("The list could not be read.")}
      </p>
      <p
        :if={@loaded? and @loaded == 0 and not @loading?}
        id={@id <> "-empty"}
        class="mb-0 mt-3 text-[12.5px] font-medium text-[#8a877f]"
      >
        {(@own_only? && @query == "" && gettext("No site has a value of its own.")) ||
          gettext("No site matches")}
      </p>

      <button
        :if={@more?}
        type="button"
        id={@id <> "-more"}
        phx-click="more"
        phx-target={@myself}
        disabled={@loading?}
        class="mt-3 flex h-10 w-full items-center justify-center rounded-[11px] border border-[#ecebe6] bg-white text-[12.5px] font-bold text-[#5b57d6] hover:bg-[#f7f6f3] disabled:cursor-wait disabled:opacity-60 max-[640px]:h-11"
      >
        {(@loading? && gettext("Loading…")) || gettext("Show more")}
      </button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :site, :map, required: true
  attr :row, :map, required: true
  attr :reset?, :boolean, required: true
  attr :act?, :boolean, required: true
  attr :myself, :any, required: true

  defp site_row(assigns) do
    ~H"""
    <div
      id={@id}
      role="listitem"
      tabindex="-1"
      data-role="site-row"
      class="bg-white px-[18px] py-[14px] outline-none focus-visible:bg-[#faf9ff]"
    >
      <div class="flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
        <div class="min-w-0 flex-1">
          <div class="flex flex-wrap items-center gap-2">
            <span
              dir="auto"
              data-role="site-name"
              class="break-words text-[13.5px] font-bold text-[#17161a]"
            >
              {@site.name}
            </span>
            <span
              :if={!@site.active}
              class="rounded-md border border-[#eceae4] bg-[#f2f1ec] px-[7px] py-0.5 text-[11px] font-semibold text-[#6f6d68]"
            >
              {gettext("Inactive")}
            </span>
            <span
              :if={Enum.any?(values(@row), &differs?/1)}
              data-role="site-differs"
              class="rounded-md border border-[#dcdbf5] bg-[#f2f1fc] px-[7px] py-0.5 text-[11px] font-semibold text-[#4f4bcc]"
            >
              {gettext("Differs")}
            </span>
          </div>
          <div dir="ltr" class="truncate text-start text-[12px] font-medium text-[#8a877f]">
            {Idna.display(@site.host)}
          </div>
        </div>
        <div :if={actions(@row) != []} class="flex flex-wrap items-center gap-2">
          <.action
            :for={action <- actions(@row)}
            :if={@act? or not runs?(action)}
            id={@id <> "-" <> dom_id(action.key)}
            action={action}
            site={@site}
            press={press(@id, "act", @site.id, action.key, @myself)}
          />
        </div>
      </div>

      <p
        :for={problem <- problems(@row)}
        data-role="site-problem"
        class="mb-0 mt-2 flex items-start gap-1.5 text-[12.5px] font-semibold text-[#8a5514]"
      >
        <.icon name="hero-exclamation-triangle" class="mt-px size-[15px] shrink-0" />
        <span>{problem}</span>
      </p>

      <p
        :if={@row[:note]}
        data-role="site-note"
        class="mb-0 mt-2 text-[12.5px] font-medium text-[#8a877f]"
      >
        {@row.note}
      </p>

      <dl :if={values(@row) != []} class="mb-0 mt-2.5 flex flex-col gap-1.5">
        <div
          :for={value <- values(@row)}
          data-role="site-value"
          data-key={value.key}
          data-source={value[:source]}
          class="flex flex-wrap items-center gap-x-2 gap-y-0.5 text-[12.5px]"
        >
          <dt class="font-medium text-[#6f6d68]">{value.label}</dt>
          <dd class="m-0 flex min-w-0 flex-wrap items-center gap-x-2 gap-y-0.5">
            <span
              dir="auto"
              data-role="site-value-text"
              class={[
                "min-w-0 font-semibold [overflow-wrap:anywhere]",
                (value[:source] in [nil, :own] && "text-[#17161a]") || "text-[#6f6d68]"
              ]}
            >
              <.link
                :if={linked?(value)}
                {Map.take(value, [:patch, :navigate])}
                class="text-[#4f4bcc] underline-offset-2 hover:underline"
              >
                {value.text}
              </.link>
              <%= if not linked?(value) do %>
                {value.text}
              <% end %>
            </span>
            <.copy_button
              :if={value[:copy?]}
              id={"#{@id}-copy-#{dom_id(value.key)}"}
              value={value.text}
              label={gettext("Copy {$label}", label: value.label)}
            />
            <span
              :if={value[:source]}
              data-role="site-value-source"
              class={["text-[11.5px]", source_class(value)]}
            >
              {source_label(value)}
            </span>
            <button
              :if={@reset? and value[:reset?]}
              type="button"
              id={"#{@id}-reset-#{dom_id(value.key)}"}
              phx-click={press(@id, "reset", @site.id, value.key, @myself)}
              data-confirm={value[:confirm]}
              aria-label={
                gettext("Reset {$setting} on {$site}", setting: value.label, site: @site.name)
              }
              class="inline-flex items-center gap-1 rounded-md border-0 bg-transparent px-1.5 py-0.5 text-[11.5px] font-semibold text-[#5b57d6] hover:bg-[#f2f1fc] pointer-coarse:min-h-11"
            >
              <.icon name="hero-arrow-path" class="size-[12px]" /> {gettext("Reset")}
            </button>
          </dd>
        </div>
      </dl>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :action, :map, required: true
  attr :site, :map, required: true
  attr :press, JS, required: true

  defp action(%{action: action} = assigns) when is_map_key(action, :patch),
    do: action_link(assign(assigns, :to, %{patch: action.patch}))

  defp action(%{action: action} = assigns) when is_map_key(action, :navigate),
    do: action_link(assign(assigns, :to, %{navigate: action.navigate}))

  defp action(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-click={@action[:js] || @press}
      data-confirm={@action[:confirm]}
      aria-label={action_label(@action, @site)}
      class={action_class(@action)}
    >
      {@action.label}
    </button>
    """
  end

  defp action_link(assigns) do
    ~H"""
    <.link
      id={@id}
      {@to}
      data-confirm={@action[:confirm]}
      aria-label={action_label(@action, @site)}
      class={action_class(@action)}
    >
      {@action.label}
    </.link>
    """
  end

  defp action_label(action, site),
    do: gettext("{$action} on {$site}", action: action.label, site: site.name)

  defp action_class(action) do
    [
      "inline-flex h-9 shrink-0 items-center rounded-[10px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-semibold no-underline hover:bg-[#f7f6f3] pointer-coarse:h-11",
      (action[:tone] == :danger && "text-[#c0473d]") || "text-[#3a382f]"
    ]
  end

  defp press(id, press, site_id, key, myself) do
    press
    |> JS.push(value: %{site: site_id, key: key}, target: myself)
    |> JS.focus(to: "#" <> id)
  end

  defp dom_id(key), do: String.replace(key, ~r/[^A-Za-z0-9_-]/, "-")

  defp linked?(value), do: is_binary(value[:patch] || value[:navigate])

  defp differs?(value), do: value[:differs?] == true

  defp source_label(%{source: :own} = value) do
    if differs?(value),
      do: gettext("set on this site"),
      else: gettext("set on this site, the same value")
  end

  defp source_label(%{source: :every_site}), do: gettext("as every site")
  defp source_label(%{source: :held}), do: gettext("held for every site")
  defp source_label(%{source: :default}), do: gettext("default")

  defp source_class(%{source: :own}), do: "font-semibold text-[#4f4bcc]"
  defp source_class(%{source: :held}), do: "font-semibold text-[#a5691a]"
  defp source_class(_inherited), do: "font-medium text-[#8a877f]"

  defp counted(counted, {total, own}) when is_function(counted, 2), do: counted.(total, own)

  defp counted(_none, {total, nil}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} site}}\n* {{{$count} sites}}",
        count: total
      )

  defp counted(_none, {total, own}) do
    gettext(
      ".input {$count :number}\n.input {$own :number}\n.match $count\none {{{$count} site, {$own} with a value of its own}}\n* {{{$count} sites, {$own} with a value of their own}}",
      count: total,
      own: own
    )
  end
end
