# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.RealtimeTableHostLive do
  @moduledoc """
  A page that mounts one gervaz table and puts gervaz's realtime forwarder on itself
  (`MishkaGervaz.Table.Realtime.attach/1`), as an admin page does, for a table no page of this
  library mounts: the visual editor's draft lists.

  The session names the table: `"resource"`, `"url_state"` and `"current_user"`.
  """

  use Phoenix.LiveView

  @impl true
  def mount(_params, session, socket) do
    new_socket =
      socket
      |> assign(:resource, session["resource"])
      |> assign(:url_state, session["url_state"])
      |> assign(:current_user, session["current_user"])
      |> MishkaGervaz.Table.Realtime.attach()

    {:ok, new_socket}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.live_component
      module={MishkaGervaz.Table.Web.Live}
      id="realtime-table"
      resource={@resource}
      current_user={@current_user}
      url_state={@url_state}
    />
    """
  end
end
