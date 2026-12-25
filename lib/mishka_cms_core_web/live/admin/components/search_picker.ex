# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.SearchPicker do
  @moduledoc """
  One choice out of a list that can grow past a screen: a button with the picked option's label,
  and under it a panel with a search box, the options a page at a time and **Show more** for the
  next page. The admin's answer to a `<select>` over sites, folders or versions, which draws every
  row the database holds on every render.

  It reads nothing until the panel is opened. Then it asks `read` for the first page, in the
  background (`MishkaGervaz.Messages.start_read/3`), and again for each search (debounced) and each
  Show more; the rows are a LiveView stream, so a page already drawn is not sent again. A search
  typed letter by letter draws only the newest answer.

      <.live_component
        module={SearchPicker}
        id="scope-picker"
        read={&MyPage.scopes(&1, &2, &3)}
        value={@active_scope}
        label={@scope_label}
        pinned={[%{id: "global", label: gettext("Global")}]}
        event="switch_scope"
        param="scope"
      />

  `read` is `(search, offset, limit -> {:ok, {options, more?}} | {:error, reason})`: the `limit`
  options after the first `offset` that hold `search` (every option for `""`), and whether any is
  left after them. An option is `%{id: id, label: label}`, with an optional `:sub` drawn under the
  label. `from_list/4` answers it from a list the page already holds.

  `pinned` options stand above the list whatever the page (Global, No folder, New folder…), and a
  search keeps those whose label or sub holds it, as `from_list/4` keeps a row. "Nothing matches"
  shows only when nothing at all is listed: no option read and no pinned one kept.

  ## A pick is the page's own event

  A row runs `Phoenix.LiveView.JS.push(event, value: %{param => id})`, to the LiveView or to
  `target` (a component's `@myself`), and closes the panel: the page hears the same event and the
  same params a `<select>`'s change sent it, and stays the one that decides what the pick means and
  whether it is allowed. The page then hands the picker its new `value` and `label`.

  Its search box belongs to a form of its own that the picker draws at the end of the `body`
  (`Phoenix.Component.portal/1`), named by the box's `form` attribute: the picker sits inside a
  page's form without its typing reaching that form's `phx-change`, and without a form inside a
  form. The box searches on every change of its text, typed, pasted or filled in, through that
  form's `phx-change`, and Enter in it stays in the picker.

  ## The keyboard

  The search box is a combobox over the list, with the keys of gervaz's own (its `.SearchSelect`
  hook, `MishkaGervaz.UIAdapters.Tailwind.search_select/1`): ArrowDown and ArrowUp move a highlight
  through the options, Enter picks the highlighted one, and with none highlighted picks nothing. A
  pick, and Escape, put the focus back on the button.

  While open its button and its search box say `aria-expanded="true"`, which is what lets a modal
  (`MishkaCmsCore.CoreComponents.modal/1`) show a panel that hangs past its edge.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.CoreComponents, only: [icon: 1]

  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Messages
  alias Phoenix.LiveView.JS

  @per_page 10

  # gervaz's keys for a combobox over a listbox, a colocated hook the host registers with the rest.
  @keys inspect(MishkaGervaz.UIAdapters.Tailwind) <> ".SearchSelect"

  @typedoc "A row of the picker."
  @type option :: %{
          required(:id) => String.t(),
          required(:label) => String.t(),
          optional(:sub) => String.t() | nil
        }

  @typedoc "What `read` answers."
  @type answer :: {:ok, {[option()], boolean()}} | {:error, term()}

  @doc "How many options a page of the picker holds."
  @spec per_page() :: pos_integer()
  def per_page, do: @per_page

  @doc """
  The `limit` options of `options` after the first `offset` whose label or sub holds `search` as a
  person sees them, in any case and without a message's bidi marks (every one for an empty search),
  and whether any is left after them: `read` for a list already in memory.
  """
  @spec from_list([option()], String.t(), non_neg_integer(), pos_integer()) :: answer()
  def from_list(options, search, offset, limit) do
    needle = shown_words(search)

    {page, rest} =
      options
      |> Enum.filter(&holds?(&1, needle))
      |> Enum.drop(offset)
      |> Enum.split(limit)

    {:ok, {page, rest != []}}
  end

  defp holds?(_option, ""), do: true

  defp holds?(option, needle),
    do: String.contains?(shown_words("#{option.label} #{option[:sub]}"), needle)

  defp shown_words(text), do: text |> Localized.unmark() |> String.trim() |> String.downcase()

  @impl true
  def mount(socket) do
    new_socket =
      assign(socket,
        query: "",
        loaded: 0,
        loaded?: false,
        loading?: false,
        more?: false,
        failed?: false,
        configured?: false,
        value: nil,
        label: nil,
        pinned: [],
        target: nil,
        class: nil,
        placeholder: nil,
        aria_label: nil
      )

    {:ok, new_socket}
  end

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> configure(assigns)
      |> start_over(assigns)
      |> assign(assigns)

    {:ok, new_socket}
  end

  defp configure(%{assigns: %{configured?: true}} = socket, _assigns), do: socket

  defp configure(socket, %{id: id}) do
    socket
    |> stream_configure(:options, dom_id: &"#{id}-option-#{&1.id}")
    |> stream(:options, [])
    |> assign(:configured?, true)
  end

  # A new pick marks another row: the search and the rows drawn are let go of, and the first page is
  # read again the next time the panel opens, as a stream does not draw a row again by itself.
  defp start_over(%{assigns: %{value: value, loaded?: true}} = socket, %{value: new})
       when new != value do
    socket
    |> assign(query: "", loaded?: false, loaded: 0, more?: false)
    |> stream(:options, [], reset: true)
  end

  defp start_over(socket, _assigns), do: socket

  @impl true
  def handle_event("open", _params, %{assigns: %{loaded?: false}} = socket) do
    new_socket = load(socket, 0)
    {:noreply, new_socket}
  end

  def handle_event("open", _params, socket), do: {:noreply, socket}

  def handle_event("search", %{"query" => query}, socket) when is_binary(query) do
    new_socket =
      case String.trim(query) do
        same when same == socket.assigns.query and socket.assigns.loaded? -> socket
        trimmed -> socket |> assign(:query, trimmed) |> load(0)
      end

    {:noreply, new_socket}
  end

  def handle_event("search", _params, socket), do: {:noreply, socket}

  def handle_event("more", _params, %{assigns: %{more?: true}} = socket) do
    new_socket = load(socket, socket.assigns.loaded)
    {:noreply, new_socket}
  end

  def handle_event("more", _params, socket), do: {:noreply, socket}

  defp load(socket, offset) do
    %{read: read, query: query} = socket.assigns

    socket
    |> assign(loading?: true, failed?: false)
    |> Messages.start_read(:page, fn -> {{query, offset}, read.(query, offset, @per_page)} end)
  end

  @impl true
  def handle_async(:page, result, socket) do
    new_socket =
      case Messages.read_answered(socket, :page) do
        {:fresh, socket} -> answered(socket, result)
        {:stale, socket} -> socket
      end

    {:noreply, new_socket}
  end

  defp answered(%{assigns: %{query: query}} = socket, {:ok, {{query, offset}, {:ok, answer}}}) do
    {options, more?} = answer

    socket
    |> assign(loaded?: true, loading?: false, more?: more?, loaded: offset + length(options))
    |> stream(:options, options, reset: offset == 0)
  end

  defp answered(%{assigns: %{query: query}} = socket, {:ok, {{asked, _offset}, _answer}})
       when asked != query,
       do: socket

  defp answered(socket, _failed_or_exit),
    do: assign(socket, loading?: false, failed?: true)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        keys: @keys,
        list: assigns.id <> "-list",
        panel: assigns.id <> "-panel",
        button: assigns.id <> "-button",
        shown: Enum.filter(assigns.pinned, &holds?(&1, shown_words(assigns.query)))
      )

    ~H"""
    <div
      id={@id}
      data-value={@value}
      class="relative"
      phx-hook={@keys}
      data-open={JS.show(to: "#" <> @panel)}
      data-close={close(@panel, @button)}
      phx-click-away={close(@panel, @button)}
      phx-window-keydown={close(@panel, @button)}
      phx-key="escape"
    >
      <button
        type="button"
        id={@button}
        aria-haspopup="listbox"
        aria-expanded="false"
        aria-controls={@panel}
        aria-label={@aria_label}
        phx-click={toggle(@panel, @button, @myself)}
        class={[
          "flex w-full min-w-0 items-center justify-between gap-2 border border-[#ecebe6] bg-white text-start font-semibold text-[#3a382f] outline-none focus:border-[#c3c1f0]",
          @class || "h-10 rounded-[11px] px-3.5 text-[12.5px]"
        ]}
      >
        <span id={@id <> "-label"} dir="auto" class="min-w-0 truncate">
          {@label || @placeholder || gettext("Choose")}
        </span>
        <.icon name="hero-chevron-down" class="size-[14px] flex-none text-[#a8a5a0]" />
      </button>

      <div
        id={@panel}
        class="hidden absolute start-0 top-full z-50 mt-1 w-full min-w-[260px] max-w-[calc(100vw-24px)] rounded-[14px] border border-[#ecebe6] bg-white p-2 shadow-[0_14px_34px_rgba(30,28,24,0.14)]"
      >
        <div class="relative mb-1.5 px-1">
          <.icon
            name="hero-magnifying-glass-mini"
            class="pointer-events-none absolute start-3.5 top-1/2 size-4 -translate-y-1/2 text-[#a8a49b]"
          />
          <input
            type="search"
            id={@id <> "-search"}
            form={@id <> "-detached"}
            name="query"
            value={@query}
            dir="auto"
            autocomplete="off"
            role="combobox"
            aria-autocomplete="list"
            aria-expanded="false"
            aria-controls={@list}
            data-free-text
            placeholder={gettext("Search")}
            aria-label={gettext("Search")}
            phx-debounce="250"
            class="h-9 w-full rounded-[10px] border border-[#ecebe6] bg-[#f7f6f3] pe-3 ps-8 text-[12.5px] font-medium text-[#1b1a18] outline-none focus:border-[#c3c1f0] max-[640px]:h-11 max-[640px]:text-[16px]"
          />
        </div>

        <div
          id={@list}
          role="listbox"
          aria-label={@aria_label}
          data-role="gervaz-relation-list"
          class="max-h-[300px] overflow-y-auto"
        >
          <.row
            :for={option <- @shown}
            id={@id <> "-pinned-" <> to_string(option.id)}
            option={option}
            chosen?={to_string(option.id) == to_string(@value)}
            pick={pick(option, @event, @param, @target, @panel, @button)}
          />
          <div id={@id <> "-rows"} phx-update="stream">
            <.row
              :for={{dom_id, option} <- @streams.options}
              id={dom_id}
              option={option}
              chosen?={to_string(option.id) == to_string(@value)}
              pick={pick(option, @event, @param, @target, @panel, @button)}
            />
          </div>

          <p
            :if={@loading? and not @loaded?}
            class="px-3 py-3 text-center text-[12px] font-medium text-[#8a877f]"
          >
            {gettext("Loading…")}
          </p>
          <p
            :if={@failed?}
            id={@id <> "-failed"}
            class="px-3 py-3 text-center text-[12px] font-medium text-[#b5495f]"
          >
            {gettext("The list could not be read.")}
          </p>
          <p
            :if={@loaded? and @loaded == 0 and not @loading? and @shown == []}
            id={@id <> "-empty"}
            class="px-3 py-3 text-center text-[12px] font-medium text-[#8a877f]"
          >
            {gettext("Nothing matches")}
          </p>

          <button
            :if={@more?}
            type="button"
            id={@id <> "-more"}
            phx-click="more"
            phx-target={@myself}
            disabled={@loading?}
            class="mt-1 flex w-full items-center justify-center rounded-[10px] border-0 bg-transparent px-2.5 py-2 text-[12.5px] font-bold text-[#5b57d6] hover:bg-[#f7f6f3] disabled:cursor-wait disabled:opacity-60 max-[640px]:min-h-11"
          >
            {(@loading? && gettext("Loading…")) || gettext("Show more")}
          </button>
        </div>
      </div>

      <.portal id={@id <> "-search-portal"} target="body">
        <form id={@id <> "-detached"} phx-change="search" phx-submit="search" phx-target={@myself}>
        </form>
      </.portal>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :option, :map, required: true
  attr :chosen?, :boolean, required: true
  attr :pick, JS, required: true

  defp row(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      role="option"
      aria-selected={to_string(@chosen?)}
      phx-click={@pick}
      class={[
        "flex w-full items-center gap-2.5 rounded-[10px] border-0 px-2.5 py-2 text-start data-[active]:bg-[#e9e7fb]! max-[640px]:min-h-11",
        (@chosen? && "bg-[#f2f1fc]") || "bg-transparent hover:bg-[#f7f6f3]"
      ]}
    >
      <span class={["size-2 flex-none rounded-full", (@chosen? && "bg-[#5b57d6]") || "bg-[#cfcdc6]"]}></span>
      <span class="min-w-0 flex-1">
        <span dir="auto" class="block break-words text-[12.5px] font-bold text-[#17161a]">
          {@option.label}
        </span>
        <span
          :if={@option[:sub]}
          dir="auto"
          class="block truncate text-[12px] font-medium text-[#6f6d68]"
        >
          {@option[:sub]}
        </span>
      </span>
    </button>
    """
  end

  defp toggle(panel, button, myself) do
    "open"
    |> JS.push(target: myself)
    |> JS.toggle(to: "#" <> panel)
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: expanding(panel, button))
    |> JS.focus(to: "#" <> panel <> " input")
  end

  # The focus goes back to the button only from inside the panel: a click away or a Tab out took it
  # elsewhere, and an Escape while the panel is shut is not the picker's.
  defp close(panel, button) do
    [to: "##{button}:has(+ ##{panel}:focus-within)"]
    |> JS.focus()
    |> JS.hide(to: "#" <> panel)
    |> JS.set_attribute({"aria-expanded", "false"}, to: expanding(panel, button))
  end

  # What says whether the panel is open: the button, and the search box as the combobox it is.
  defp expanding(panel, button), do: "##{button}, ##{panel} input"

  defp pick(option, event, param, target, panel, button) do
    push = [value: %{param => to_string(option.id)}]
    push = (target && Keyword.put(push, :target, target)) || push

    event
    |> JS.push(push)
    |> JS.focus(to: "#" <> button)
    |> JS.hide(to: "#" <> panel)
    |> JS.set_attribute({"aria-expanded", "false"}, to: expanding(panel, button))
  end
end
