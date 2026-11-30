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

  A press that closes the window sends the page `close_window`; the page decides one message later,
  after every `{:form_dirty, ...}` already sent, so an Escape pressed right after typing asks too.
  With nothing typed the window hides at once; else "Discard your changes?" opens
  (`MishkaCmsCoreWeb.Live.Admin.Ask`): Discard hides it, Keep editing leaves it open. A
  `close_window` for a window that is not open (every window binds Escape, hidden ones too) is
  dropped. A form's own Cancel asks nothing: the page answers gervaz's `{:form_cancelled, resource}`
  with `close/2`, and closes the window with `close/2` after a save too.

  A gervaz form keeps what was typed while its window is hidden. A page that opens a window with
  `open/2` (not `show/3`, which starts the form over) carries a number in the form's component id
  and names that assign with `attach/2`'s `start_over:`; `discard/2` adds one to it, so the form is
  mounted again from what is saved.

  `open?/2` says whether a window is open: one opened with `open/2`, `show/3` or a button that runs
  `opened/2` is counted, and every close takes it off.
  """

  import Phoenix.Component, only: [assign: 3, update: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, push_event: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @close :mishka_cms_close_window

  @doc """
  Puts the window hooks on the page, and `Ask` when the page did not attach it. `opts`:

    * `:outside` - prefixes of form ids that sit outside any window: their `{:form_dirty, ...}`
      is left to the page and not counted (`[]`)
    * `:start_over` - the assign (a number in the window forms' component ids) `discard/2` adds
      one to (`nil`)

  Every other `{:form_dirty, ...}` is kept here (`dirty?/1`) and does not reach the page.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), keyword()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    outside = Keyword.get(opts, :outside, [])

    socket
    |> with_ask()
    |> assign(:window_start_over, Keyword.get(opts, :start_over))
    |> assign(:dirty_forms, MapSet.new())
    |> assign(:open_windows, MapSet.new())
    |> attach_hook(:mishka_cms_windows, :handle_event, &window_event/3)
    |> attach_hook(:mishka_cms_windows, :handle_info, &window_info(&1, &2, outside))
  end

  defp with_ask(%{assigns: %{question: _question}} = socket), do: socket
  defp with_ask(socket), do: Ask.attach(socket)

  @doc "The `request_close` of the window `id`: its close button, backdrop and Escape ask the page."
  @spec ask_close(String.t()) :: JS.t()
  def ask_close(id), do: JS.push("close_window", value: %{id: id})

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
  def open?(%{open_windows: open}, id), do: MapSet.member?(open, id)
  def open?(_assigns, _id), do: false

  @doc "Whether a form in a window of the page holds changes."
  @spec dirty?(map()) :: boolean()
  def dirty?(%{dirty_forms: dirty}), do: MapSet.size(dirty) > 0
  def dirty?(_assigns), do: false

  @doc "Shows the window `id`."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, id) do
    socket
    |> track(&MapSet.put(&1, id))
    |> exec(id, Tailwind.show_window(id))
  end

  @doc "Hides the window `id` and forgets that its forms held changes."
  @spec close(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def close(socket, id) do
    socket
    |> forget_dirty()
    |> track(&MapSet.delete(&1, id))
    |> exec(id, Tailwind.hide_window(id))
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

  defp track(%{assigns: %{open_windows: open}} = socket, change),
    do: assign(socket, :open_windows, change.(open))

  defp track(socket, _change), do: socket

  defp forget_dirty(%{assigns: %{dirty_forms: _dirty}} = socket),
    do: assign(socket, :dirty_forms, MapSet.new())

  defp forget_dirty(socket), do: socket

  defp window_event("close_window", %{"id" => id}, socket) when is_binary(id) do
    send(self(), {@close, id})
    {:halt, socket}
  end

  defp window_event("window_opened", %{"id" => id}, socket) when is_binary(id),
    do: {:halt, track(socket, &MapSet.put(&1, id))}

  defp window_event(_event, _params, socket), do: {:cont, socket}

  defp window_info({:form_dirty, form_id, dirty?}, socket, outside) do
    case Enum.any?(outside, &String.starts_with?(to_string(form_id), &1)) do
      true -> {:cont, socket}
      false -> {:halt, update(socket, :dirty_forms, &mark(&1, form_id, dirty?))}
    end
  end

  defp window_info({@close, id}, socket, _outside) do
    case open?(socket.assigns, id) do
      true -> {:halt, request_close(socket, id)}
      false -> {:halt, socket}
    end
  end

  defp window_info(_message, socket, _outside), do: {:cont, socket}

  defp mark(dirty, form_id, true), do: MapSet.put(dirty, form_id)
  defp mark(dirty, form_id, _clean), do: MapSet.delete(dirty, form_id)

  defp exec(socket, id, js),
    do: push_event(socket, "gervaz:exec-js", %{target: id, js: Jason.encode!(js.ops)})
end
