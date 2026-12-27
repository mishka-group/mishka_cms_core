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

  @decide :mishka_cms_leave

  @doc "Puts the hooks that answer a held link or a held Back on the page, after `Windows.attach/2`."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket) do
    socket
    |> assign(:leave_path, nil)
    |> attach_hook(:mishka_cms_leave, :handle_params, &located/3)
    |> attach_hook(:mishka_cms_leave, :handle_event, &leaving/3)
    |> attach_hook(:mishka_cms_leave, :handle_info, &decided/2)
  end

  @doc "Whether leaving the page would lose what a form of it, or of an open window, holds."
  @spec changed?(map()) :: boolean()
  def changed?(assigns), do: Windows.inline_dirty?(assigns) or in_window?(assigns)

  defp in_window?(%{open_windows: open} = assigns), do: open != [] and Windows.dirty?(assigns)

  attr :changed?, :boolean, required: true, doc: "`changed?/1` of the page's assigns"
  attr :question, :any, required: true, doc: "the page's `@question`"
  attr :id, :string, default: "admin-leave-guard"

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
      data-forms="true"
      hidden
    ></span>
    """
  end

  defp located(_params, uri, socket),
    do: {:cont, assign(socket, :leave_path, URI.parse(uri).path)}

  # The address comes from the browser, so only a path of this site is opened. It is decided one
  # message later, after the form has said that a change made right before the press holds.
  defp leaving("leaving", %{"to" => "/" <> rest = to} = params, socket) do
    unless String.starts_with?(rest, "/") or String.contains?(rest, "\\"),
      do: send(self(), {@decide, to, params})

    {:halt, socket}
  end

  defp leaving("leaving", _nowhere, socket), do: {:halt, socket}
  defp leaving(_event, _params, socket), do: {:cont, socket}

  defp decided({@decide, to, params}, socket) do
    case changed?(socket.assigns) and not stays?(socket.assigns, to, params) do
      true -> {:halt, Ask.discard(socket, lost(socket.assigns), &discard(&1, to, params))}
      false -> {:halt, go(socket, to, params)}
    end
  end

  defp decided(_message, socket), do: {:cont, socket}

  defp stays?(%{leave_path: path} = assigns, to, %{"patch" => true}),
    do: URI.parse(to).path == path and not in_window?(assigns)

  defp stays?(_assigns, _to, _params), do: false

  defp lost(assigns) do
    case in_window?(assigns) do
      true -> gettext("What you typed in this window is lost.")
      false -> gettext("What you typed or chose on this page is lost.")
    end
  end

  defp discard(%{assigns: %{open_windows: open}} = socket, to, params) do
    open
    |> Enum.reduce(socket, &Windows.close(&2, &1))
    |> go(to, params)
  end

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
