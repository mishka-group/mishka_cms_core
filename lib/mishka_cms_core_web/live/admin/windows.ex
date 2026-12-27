# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Windows do
  @moduledoc """
  Opens and closes, from the server, a gervaz window that stays rendered on an admin page
  (`MishkaGervaz.UIAdapters.Tailwind.window/1`, usually holding a gervaz form), and asks
  "Discard your changes?" before one whose form holds changes closes.

  gervaz gives the window, its `show_window/2` and `hide_window/2` (`Phoenix.LiveView.JS`), its
  `request_close` (the close button, the backdrop and Escape ask the page instead of closing) and
  the form's `notify_dirty` (`{:form_dirty, id, dirty?}` sent to the page). This module joins them
  for a page: the window's transition runs on the client, so `open/2` and `close/2` push the JS over
  the `gervaz:exec-js` bridge the host's admin script runs, rather than toggling an assign.

      def mount(_params, _session, socket), do: {:ok, Windows.attach(socket)}

      <button phx-click={Windows.show("price-window", MyExtension.Price)}>Add a price</button>

      <.window id="price-window" request_close={Windows.ask_close("price-window")}>
        <.live_component module={MishkaGervaz.Form.Web.Live} id="price-form" notify_dirty ... />
      </.window>

      <Ask.window question={@question} />

  A press that closes the window sends the page `close_window`, after a change its focused field
  still waits to send (`send_typing/2`); the page decides one message later, after every
  `{:form_dirty, ...}` already sent, so an Escape pressed right after typing asks too.
  With nothing typed the window hides at once; else "Discard your changes?" opens
  (`MishkaCmsCoreWeb.Live.Admin.Ask`): Discard hides it, Keep editing leaves it open. A
  `close_window` for a window the page does not track (every window binds Escape, hidden ones too,
  and a window still drawn after a LiveView reconnect is no longer tracked) hides it at once and
  asks nothing, so Cancel, the close button and Escape always close the window drawn.

  A form's own Cancel asks the same question while the form holds changes, in a window or out of
  one, when its resource names `MishkaCmsCoreWeb.Live.Admin.CancelAsks`; without it a gervaz form
  cancels at once. The page answers gervaz's `{:form_cancelled, resource}` with `close/2`, and
  closes the window with `close/2` after a save too.

  A gervaz form keeps what was typed while its window is hidden. A page that opens a window with
  `open/2` (not `show/3`, which starts the form over) carries a number in the form's component id
  and names that assign with `attach/2`'s `start_over:`; `discard/2` adds one to it, so the form is
  mounted again from what is saved.

  Every panel of a page hears an Escape. Only one answers a press: the question over the windows,
  else the window or drawer opened last. The ones under it stay open for the next press, and the
  focus goes back one step, to what opened the one that closed.

  `open?/2` says whether a window is open: one opened with `open/2`, `show/3` or a button that runs
  `opened/2` is counted, and every close takes it off.

  ## A drawer

  A drawer opens from the right (a bottom sheet on a phone) and is kept the same way: draw it with
  `drawer/1`, which asks the page before it closes, and open it with `open(socket, id, :drawer)`.
  Escape and a press outside close it as they close a window, asking first when a form in it holds
  changes; `close/2` hides it with the drawer's own motion. A drawer holds at most two actions in
  its foot: what it is for, and Cancel.

      <Windows.drawer id="trigger-drawer" title={gettext("Change the trigger")}>
        ...
      </Windows.drawer>

  ## A window of the admin's own

  A window drawn with `MishkaCmsCore.CoreComponents.modal/1` or
  `MishkaCmsCoreWeb.Live.Admin.Components.DetailModal.shell/1` is kept the same way: give it
  `request_close={Windows.ask_close(id, :modal)}` and open it with `open(socket, id, :modal)`. One
  the page draws only while it is open (`:if`, with `show`) is a `:drawn` one in both calls: opening
  it only counts it, and the page stops drawing it in `attach/2`'s `closed:`, which hears every
  close of a window, whoever closed it:

      Windows.attach(socket, closed: fn socket, "price-window" -> assign(socket, :price, nil) end)

  What a button inside a window would take away, another record in the same form, is asked about
  with `before_loss/3`.

  ## An inline form on a tab

  A form drawn in a page's tab, not in a window (a record's Settings tab), is guarded the same way
  when the page changes tab. Name its form ids' prefixes in `attach/2`'s `inline:`; its
  `{:form_dirty, ...}` is counted here (`inline_dirty?/1`) and still reaches the page. Pass
  `guard={Windows.inline_dirty?(assigns)}` to `MishkaCmsCoreWeb.Live.Admin.RecordPage.frame/1` or
  `tabs/1`: while the form holds changes its tabs push `change_tab` instead of patching, and this
  module answers it with "Discard your changes?" (Discard changes the tab, Keep editing stays);
  while it holds none, the tabs are plain links and change at once.

      socket |> Windows.attach(inline: ["workflow-settings"])

      <RecordPage.tabs tabs={@tab_links} tab={@tab.key} guard={Windows.inline_dirty?(assigns)} />
  """

  use Phoenix.Component
  import Phoenix.LiveView, only: [attach_hook: 4, push_event: 3, push_patch: 2, send_update: 2]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.CoreComponents
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, CancelAsks}
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @close :mishka_cms_close_window
  @before_loss :mishka_cms_before_loss
  @form_cancel CancelAsks.asked()

  @kinds %{"window" => :window, "drawer" => :drawer, "modal" => :modal, "drawn" => :drawn}

  @typedoc """
  How a window is shown and hidden: gervaz's window or drawer, the admin's own modal, or one the
  page draws only while it is open.
  """
  @type kind :: :window | :drawer | :modal | :drawn

  @doc """
  Puts the window hooks on the page, and `Ask` when the page did not attach it. `opts`:

    * `:outside` - prefixes of form ids that sit outside any window: their `{:form_dirty, ...}`
      is left to the page and not counted (`[]`)
    * `:start_over` - the assign (a number in the window forms' component ids) `discard/2` adds
      one to (`nil`)
    * `:closed` - `fn socket, id -> socket end`, run after the window `id` closed: what the page
      keeps for an open window goes there (`nil`)
    * `:inline` - prefixes of form ids drawn inline in a tab: their changes are counted for a tab
      change (`inline_dirty?/1`) and their `{:form_dirty, ...}` still reaches the page (`[]`)

  Every other `{:form_dirty, ...}` is kept here (`dirty?/1`) and does not reach the page.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), keyword()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    prefixes = %{outside: Keyword.get(opts, :outside, []), inline: Keyword.get(opts, :inline, [])}

    socket
    |> with_ask()
    |> assign(:window_start_over, Keyword.get(opts, :start_over))
    |> assign(:window_closed, Keyword.get(opts, :closed))
    |> assign(:dirty_forms, MapSet.new())
    |> assign(:dirty_inline, MapSet.new())
    |> assign(:open_windows, [])
    |> assign(:window_escape, nil)
    |> assign(:window_kinds, %{})
    |> attach_hook(:mishka_cms_windows, :handle_event, &window_event/3)
    |> attach_hook(:mishka_cms_windows, :handle_info, &window_info(&1, &2, prefixes))
  end

  defp with_ask(%{assigns: %{question: _question}} = socket), do: socket
  defp with_ask(socket), do: Ask.attach(socket)

  @doc """
  The `request_close` of the window `id`: its close button, backdrop and Escape ask the page. `kind`
  is the one it is opened with (`open/3`).
  """
  @spec ask_close(String.t(), kind()) :: JS.t()
  def ask_close(id, kind \\ :window)

  def ask_close(id, :window),
    do: id |> send_typing() |> JS.push("close_window", value: %{id: id})

  def ask_close(id, kind),
    do: id |> send_typing() |> JS.push("close_window", value: %{id: id, kind: kind})

  @doc """
  Sends what the focused field in the element `id` holds, if its `phx-debounce` still waits, so the
  page hears the change before what comes next in the same command. LiveView lets go of a waiting
  change when its field loses the focus; Escape takes the focus from nothing, nor does a tap on a
  button in every browser. The field is told that it lost the focus, and keeps it. A code editor or
  a rich-text editor passes that on to the form field it writes in.

      id |> Windows.send_typing() |> JS.push("done")
  """
  @spec send_typing(JS.t(), String.t()) :: JS.t()
  def send_typing(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.dispatch("blur",
      to: "##{id} :is(input, textarea, select, [contenteditable]):focus",
      bubbles: false
    )
    |> JS.dispatch("focusout", to: "##{id} [contenteditable]:focus")
  end

  @doc "Adds to `js` the push that counts the window `id` as open (`open?/2`)."
  @spec opened(JS.t(), String.t()) :: JS.t()
  def opened(js \\ %JS{}, id), do: JS.push(js, "window_opened", value: %{id: id})

  @doc """
  What a button that opens the window `id` on the client runs: the gervaz form `form` in it (its
  resource, or its component id) starts over as an empty create form
  (`MishkaGervaz.Form.Web.Live.reset/2`), the window is counted as open (`opened/2`) and it shows
  through `show_window/2`.
  """
  @spec show(JS.t(), String.t(), module() | String.t()) :: JS.t()
  def show(js \\ %JS{}, id, form) when is_binary(id) do
    js
    |> MishkaGervaz.Form.Web.Live.reset(form_id(form))
    |> opened(id)
    |> Tailwind.show_window(id)
  end

  defp form_id(id) when is_binary(id), do: id
  defp form_id(resource), do: MishkaGervaz.Resource.Info.Form.component_id(resource)

  @doc "Whether the window `id` is open on the page."
  @spec open?(map(), String.t()) :: boolean()
  def open?(%{open_windows: open}, id), do: id in open
  def open?(_assigns, _id), do: false

  @doc "Whether a form in a window of the page holds changes."
  @spec dirty?(map()) :: boolean()
  def dirty?(%{dirty_forms: dirty}), do: MapSet.size(dirty) > 0
  def dirty?(_assigns), do: false

  @doc "Whether the form `form_id`, in a window of the page, holds changes."
  @spec dirty?(map(), String.t()) :: boolean()
  def dirty?(%{dirty_forms: dirty}, form_id), do: MapSet.member?(dirty, form_id)
  def dirty?(_assigns, _form_id), do: false

  @doc """
  Runs `run` (`fn socket -> socket end`), which takes away what a form in an open window holds: at
  once while none holds changes, else after "Discard your changes?" is answered with Discard, `body`
  saying what is lost. It is decided one message later, so a change made right before the press
  counts.
  """
  @spec before_loss(
          Phoenix.LiveView.Socket.t(),
          String.t(),
          (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())
        ) :: Phoenix.LiveView.Socket.t()
  def before_loss(socket, body, run) when is_binary(body) and is_function(run, 1) do
    send(self(), {@before_loss, body, run})
    socket
  end

  @doc "Whether an inline form of the page (`attach/2`'s `inline:`) holds changes."
  @spec inline_dirty?(map()) :: boolean()
  def inline_dirty?(%{dirty_inline: dirty}), do: MapSet.size(dirty) > 0
  def inline_dirty?(_assigns), do: false

  @doc """
  The page changes to the tab at `to` (a path of the page): at once while no inline form holds
  changes, else after "Discard your changes?" is answered with Discard.
  """
  @spec change_tab(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def change_tab(socket, "/" <> _path = to) do
    case inline_dirty?(socket.assigns) do
      false ->
        push_patch(socket, to: to)

      true ->
        body = gettext("What you typed on this tab is lost.")

        Ask.discard(
          socket,
          body,
          &(&1 |> assign(:dirty_inline, MapSet.new()) |> push_patch(to: to))
        )
    end
  end

  @doc "Shows the window `id`, a gervaz window unless `kind` says otherwise, and counts it as open."
  @spec open(Phoenix.LiveView.Socket.t(), String.t(), kind()) :: Phoenix.LiveView.Socket.t()
  def open(socket, id, kind \\ :window) do
    socket
    |> track_open(id)
    |> remember_kind(id, kind)
    |> exec(id, show_js(kind, id))
  end

  @doc """
  Hides the window `id`, forgets that its forms held changes, and runs the page's `closed:`
  (`attach/2`).
  """
  @spec close(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def close(socket, id) do
    kind = kind_of(socket, id)

    socket
    |> forget_dirty()
    |> track_closed(id)
    |> exec(id, hide_js(kind, id))
    |> tell_closed(id)
  end

  defp tell_closed(%{assigns: %{window_closed: closed}} = socket, id)
       when is_function(closed, 2),
       do: closed.(socket, id)

  defp tell_closed(socket, _id), do: socket

  defp hide(socket, id), do: exec(socket, id, hide_js(kind_of(socket, id), id))

  defp show_js(:drawer, id), do: Tailwind.show_drawer(id)
  defp show_js(:window, id), do: Tailwind.show_window(id)
  defp show_js(:modal, id), do: CoreComponents.show_modal(id)
  defp show_js(:drawn, _id), do: nil
  defp hide_js(:drawer, id), do: Tailwind.hide_drawer(id)
  defp hide_js(:window, id), do: Tailwind.hide_window(id)
  defp hide_js(:modal, id), do: CoreComponents.hide_modal(id)
  defp hide_js(:drawn, _id), do: nil

  defp remember_kind(%{assigns: %{window_kinds: kinds}} = socket, id, kind),
    do: assign(socket, :window_kinds, Map.put(kinds, id, kind))

  defp remember_kind(socket, _id, _kind), do: socket

  defp kind_of(%{assigns: %{window_kinds: %{} = kinds}}, id), do: Map.get(kinds, id, :window)
  defp kind_of(_socket, _id), do: :window

  @doc """
  A drawer kept by this module: gervaz's drawer from the page's UI adapter (`ui`, the admin's by
  default), whose close button, backdrop and Escape ask the page first (`ask_close/1`). Every other
  attribute and slot goes to the drawer as it is (`MishkaGervaz.UIAdapters.Tailwind.drawer/1`).
  """
  attr(:id, :string, required: true)
  attr(:ui, :atom, default: MishkaCmsCoreWeb.UIAdapters.Admin)
  attr(:rest, :global, include: ~w(title sub icon tone chips class show))
  slot(:inner_block)
  slot(:actions)
  slot(:footer)

  @spec drawer(map()) :: Phoenix.LiveView.Rendered.t()
  def drawer(assigns) do
    drawer =
      assigns
      |> Map.delete(:rest)
      |> Map.merge(assigns.rest)
      |> Map.merge(%{__changed__: nil, request_close: ask_close(assigns.id)})

    assigns.ui.drawer(drawer)
  end

  @doc """
  The Discard of "Discard your changes?": hides the window `id` as `close/2` does and drops what its
  forms held, through the page's `start_over:` assign (`attach/2`).
  """
  @spec discard(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def discard(%{assigns: %{window_start_over: key}} = socket, id)
      when is_atom(key) and key != nil do
    socket
    |> update(key, &(&1 + 1))
    |> close(id)
  end

  def discard(socket, id), do: close(socket, id)

  @doc """
  The window `id` asks to close: it hides at once while nothing in it holds changes, else
  "Discard your changes?" opens.
  """
  @spec request_close(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def request_close(socket, id) do
    case dirty?(socket.assigns) do
      false ->
        close(socket, id)

      true ->
        body = gettext("What you typed in this window is lost.")
        Ask.discard(socket, body, &discard(&1, id))
    end
  end

  # The open windows, the one opened last first. An Escape heard from now on is a new press.
  defp track_open(%{assigns: %{open_windows: open}} = socket, id),
    do: assign(socket, open_windows: [id | List.delete(open, id)], window_escape: nil)

  defp track_open(socket, _id), do: socket

  defp track_closed(%{assigns: %{open_windows: open}} = socket, id),
    do: assign(socket, :open_windows, List.delete(open, id))

  defp track_closed(socket, _id), do: socket

  defp forget_dirty(%{assigns: %{dirty_forms: _dirty}} = socket),
    do: assign(socket, :dirty_forms, MapSet.new())

  defp forget_dirty(socket), do: socket

  defp window_event("close_window", %{"kind" => kind, "id" => id} = params, socket)
       when is_map_key(@kinds, kind) and is_binary(id) do
    known = remember_kind(socket, id, @kinds[kind])
    window_event("close_window", Map.delete(params, "kind"), known)
  end

  defp window_event("close_window", %{"id" => id, "key" => "Escape"}, socket)
       when is_binary(id) do
    %{assigns: %{window_escape: %{top: top}}} = heard = hear_escape(socket, id)

    if top in [nil, id], do: send(self(), {@close, id})
    {:halt, heard}
  end

  defp window_event("close_window", %{"id" => id}, socket) when is_binary(id) do
    send(self(), {@close, id})
    {:halt, socket}
  end

  defp window_event("window_opened", %{"id" => id}, socket) when is_binary(id),
    do: {:halt, track_open(socket, id)}

  defp window_event("change_tab", %{"to" => "/" <> rest = to}, socket) do
    case String.starts_with?(rest, ["/", "\\"]) do
      true -> {:halt, socket}
      false -> {:halt, change_tab(socket, to)}
    end
  end

  defp window_event(_event, _params, socket), do: {:cont, socket}

  # One press of Escape sends `close_window` once for every panel drawn, so an id heard again is the
  # next press. What is on top is read as the press starts: once it closed, the panels under it
  # still tell of the same press.
  defp hear_escape(%{assigns: %{window_escape: press} = assigns} = socket, id) do
    heard =
      case press do
        %{heard: ids} -> if id in ids, do: [id], else: [id | ids]
        nil -> [id]
      end

    top = if heard == [id], do: on_top(assigns), else: press.top
    assign(socket, :window_escape, %{top: top, heard: heard})
  end

  defp on_top(%{question: %{}}), do: :question
  defp on_top(%{open_windows: [id | _under]}), do: id
  defp on_top(_nothing_open), do: nil

  defp window_info({:form_dirty, form_id, dirty?}, socket, prefixes) do
    id = to_string(form_id)

    cond do
      String.starts_with?(id, prefixes.inline) ->
        {:cont, update(socket, :dirty_inline, &mark(&1, id, dirty?))}

      String.starts_with?(id, prefixes.outside) ->
        {:cont, socket}

      true ->
        {:halt, update(socket, :dirty_forms, &mark(&1, form_id, dirty?))}
    end
  end

  defp window_info({@close, id}, socket, _prefixes) do
    case open?(socket.assigns, id) do
      true -> {:halt, request_close(socket, id)}
      false -> {:halt, hide(socket, id)}
    end
  end

  defp window_info({@before_loss, body, run}, socket, _prefixes) do
    case dirty?(socket.assigns) do
      true -> {:halt, Ask.discard(socket, body, &(&1 |> forget_dirty() |> run.()))}
      false -> {:halt, run.(socket)}
    end
  end

  defp window_info({@form_cancel, form}, socket, _prefixes) do
    body = gettext("What you typed or chose in this form is lost.")
    {:halt, Ask.discard(socket, body, &cancel_form(&1, form))}
  end

  defp window_info(_message, socket, _prefixes), do: {:cont, socket}

  # What the form's Cancel does: it starts over, and the page is told where the form tells it.
  defp cancel_form(socket, %{id: id, tells: resource, record_id: record_id, step: step}) do
    send_update(MishkaGervaz.Form.Web.Live,
      id: id,
      record_id: record_id,
      reset: true,
      open_step: step
    )

    if resource, do: send(self(), {:form_cancelled, resource})

    socket
    |> update(:dirty_forms, &MapSet.delete(&1, id))
    |> update(:dirty_inline, &MapSet.delete(&1, id))
  end

  defp mark(dirty, form_id, true), do: MapSet.put(dirty, form_id)
  defp mark(dirty, form_id, _clean), do: MapSet.delete(dirty, form_id)

  defp exec(socket, _id, nil), do: socket

  defp exec(socket, id, js),
    do: push_event(socket, "gervaz:exec-js", %{target: id, js: Jason.encode!(js.ops)})
end
