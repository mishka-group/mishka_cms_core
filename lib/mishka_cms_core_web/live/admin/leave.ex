# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Leave do
  @moduledoc """
  Asks "Discard your changes?" before an admin page is left while a form of it holds changes.

  A window's close button and Escape, and the page's tabs, ask by themselves
  (`MishkaCmsCoreWeb.Live.Admin.Windows`). This adds the ways off the page: a link of the menu or the
  text, the browser's Back and Forward, and a closed tab, which the browser asks about in its own
  words. Its browser half is `PbLeaveGuard`, the guard of the admin's own bundle
  (`mishka_cms_builder`): no `Phoenix.LiveView.JS` command hears a tab close, or holds a link the
  page does not draw.

      def mount(_params, _session, socket),
        do: {:ok, socket |> Windows.attach(inline: ["media_form"]) |> Leave.attach()}

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />

  What counts is what `Windows` counts: a form in an open window, and an inline form of the page
  (`Windows.attach/2`'s `inline:`). A link that only changes the page's own query, another folder or
  page of a table, keeps the inline forms drawn, so it goes at once. Discard closes the open windows
  and goes on; Keep editing stays.

  ## A page whose address draws its forms

  A page whose tab, record or window is in its query names those parameters:

      socket |> Windows.attach(inline: ["workflow-settings"]) |> Leave.attach(params: ["tab"])

  A link or Back that changes one of them, or the path, asks; one that keeps them all goes at once,
  over an open window too, which stays as it was. Once such an address opened, the inline forms of
  the one before are gone and count no more, and a question that was open over it goes too, with the
  window it was about. A second Back does not get there: the guard keeps the page, and the question
  open, while something typed would go with it.

  ## What a page does itself

  An event of the page that opens another address of it, a card of a list, goes through `open/2`. A
  form the page draws anew, after its own Discard, is taken off with `forget/1`, and a page load
  after a save goes through `let_go/1`.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView,
    only: [
      attach_hook: 4,
      navigation_type: 2,
      push_event: 3,
      push_navigate: 2,
      push_patch: 2,
      redirect: 2
    ]

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias Phoenix.LiveView.JS

  @decide :mishka_cms_leave
  @guard "admin-leave-guard"

  @typedoc "What a page says of its own forms (`attach/2`)."
  @type option ::
          {:params, [String.t()]}
          | {:changed?, (map() -> boolean())}
          | {:discarded, (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())}

  @doc """
  Puts the hooks that answer a held link or a held Back on the page, after `Windows.attach/2`. `opts`:

    * `:params` - the parameters of the page's query that draw a form or open a window, see "A page
      whose address draws its forms". Without it an address of the same path asks over an open window
      alone (`nil`)
    * `:changed?` - a function of the assigns that says whether a form drawn on the page, outside a
      window, holds changes, for a page whose form may go without its address changing. The page then
      knows what is drawn, so an address takes nothing off by itself (`Windows.inline_dirty?/1`)
    * `:discarded` - a function of the socket, run by Discard, that drops what the page itself keeps
      of what was typed (none)
  """
  @spec attach(Phoenix.LiveView.Socket.t(), [option()]) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    socket
    |> assign(:leave_place, nil)
    |> assign(:leave_params, Keyword.get(opts, :params))
    |> assign(:leave_changed, Keyword.get(opts, :changed?))
    |> assign(:leave_discarded, Keyword.get(opts, :discarded, &Function.identity/1))
    |> attach_hook(:mishka_cms_leave, :handle_params, &located/3)
    |> attach_hook(:mishka_cms_leave, :handle_event, &leaving/3)
    |> attach_hook(:mishka_cms_leave, :handle_info, &decided/2)
  end

  @doc "Whether leaving the page would lose what a form of it, or of an open window, holds."
  @spec changed?(map()) :: boolean()
  def changed?(assigns), do: on_page?(assigns) or in_window?(assigns)

  defp on_page?(%{leave_changed: changed?} = assigns) when is_function(changed?, 1),
    do: changed?.(assigns)

  defp on_page?(assigns), do: Windows.inline_dirty?(assigns)

  defp in_window?(%{open_windows: open} = assigns), do: open != [] and Windows.dirty?(assigns)

  @doc """
  Opens `to`, an address of this page, from an event of the page: at once while nothing it takes away
  holds changes, else after "Discard your changes?" is answered with Discard.
  """
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, "/" <> _path = to), do: ask_or_go(socket, to, %{"patch" => true})

  @doc """
  Says that the inline form `form_id` holds no changes any more, as a gervaz form that is drawn says
  itself: for one the page, or a part of it, draws anew under another id.
  """
  @spec forget(String.t()) :: :ok
  def forget(form_id) when is_binary(form_id) do
    send(self(), {:form_dirty, form_id, false})
    :ok
  end

  @doc """
  Lets the page go with no question of the browser, before a `redirect/2` that follows a save: the
  guard may still be armed there, as the save is not drawn yet. For the guard drawn under its default
  id.
  """
  @spec let_go(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def let_go(socket) do
    js = JS.set_attribute({"data-armed", "false"}, to: "#" <> @guard)
    push_event(socket, "gervaz:exec-js", %{target: @guard, js: JSON.encode!(js.ops)})
  end

  attr :changed?, :boolean, required: true, doc: "`changed?/1` of the page's assigns"
  attr :question, :any, required: true, doc: "the page's `@question`"
  attr :id, :string, default: @guard

  attr :back?, :boolean,
    default: true,
    doc:
      "whether Back and Forward are held too; false holds the links alone, for a form whose address opens it again as it was typed"

  @doc """
  The browser's half, armed while the page holds changes. Drawn once in the page. An open question
  has asked already, so nothing is held under it.
  """
  @spec guard(map()) :: Phoenix.LiveView.Rendered.t()
  def guard(assigns) do
    ~H"""
    <span
      id={@id}
      phx-hook="PbLeaveGuard"
      data-armed={to_string(@changed? and is_nil(@question))}
      data-asking={to_string(not is_nil(@question))}
      data-forms={to_string(@back?)}
      hidden
    ></span>
    """
  end

  defp located(_params, uri, %{assigns: %{leave_place: before, leave_params: names}} = socket) do
    place = place(uri, names)
    new_socket = assign(socket, :leave_place, place)

    case names == nil or before in [nil, place] do
      true -> {:cont, new_socket}
      false -> {:cont, new_socket |> unasked() |> forgotten()}
    end
  end

  # What of an address draws the page's forms: its path, and the parameters the page named.
  defp place(address, nil), do: {URI.parse(address).path, %{}}

  defp place(address, names) do
    uri = URI.parse(address)
    {uri.path, (uri.query || "") |> URI.decode_query() |> Map.take(names)}
  end

  defp unasked(%{assigns: %{question: %{}} = assigns} = socket) do
    cond do
      in_window?(assigns) -> socket |> assign(:question, nil) |> put_away()
      on_page?(assigns) -> assign(socket, :question, nil)
      true -> socket
    end
  end

  defp unasked(socket), do: socket

  defp forgotten(%{assigns: %{leave_changed: nil}} = socket),
    do: assign(socket, :dirty_inline, MapSet.new())

  defp forgotten(socket), do: socket

  # The address comes from the browser, so only a path of this site is opened. It is decided one
  # message later, after the form has said that a change made right before the press holds.
  defp leaving("leaving", %{"to" => "/" <> rest = to} = params, socket) do
    unless String.starts_with?(rest, "/") or String.contains?(rest, "\\"),
      do: send(self(), {@decide, to, params})

    {:halt, socket}
  end

  defp leaving("leaving", _nowhere, socket), do: {:halt, socket}
  defp leaving(_event, _params, socket), do: {:cont, socket}

  defp decided({@decide, to, params}, socket), do: {:halt, ask_or_go(socket, to, params)}
  defp decided(_message, socket), do: {:cont, socket}

  defp ask_or_go(%{assigns: assigns} = socket, to, params) do
    case changed?(assigns) and not stays?(assigns, to, params) do
      true -> Ask.discard(socket, lost(assigns), &(&1 |> put_away() |> go(to, params)))
      false -> go(socket, to, params)
    end
  end

  defp stays?(%{leave_place: place, leave_params: names} = assigns, to, %{"patch" => true}),
    do: place(to, names) == place and (names != nil or not in_window?(assigns))

  defp stays?(_assigns, _to, _params), do: false

  defp lost(assigns) do
    case in_window?(assigns) do
      true -> gettext("What you typed in this window is lost.")
      false -> gettext("What you typed or chose on this page is lost.")
    end
  end

  defp put_away(%{assigns: %{open_windows: open, leave_discarded: discarded}} = socket),
    do: Enum.reduce(open, discarded.(socket), &Windows.discard(&2, &1))

  defp go(socket, _to, %{"step" => true}), do: push_event(socket, "pb:leave-step", %{})

  # A page of another `live_session` is a page load.
  defp go(socket, to, params) do
    case {navigation_type(socket, to), params} do
      {:href, _params} -> redirect(socket, to: to)
      {:patch, %{"patch" => true}} -> push_patch(socket, to: to)
      _live -> push_navigate(socket, to: to)
    end
  end
end
