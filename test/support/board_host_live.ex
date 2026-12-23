# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.BoardHostLive do
  @moduledoc """
  An extension's admin page with a board of its own (`MishkaCmsCore.Dashboard.Board`): the session
  names the viewer (`"current_user"`), the board's `"event"` and `"layout"`, and its `"context"`. An
  event or a message the board leaves to the page is counted in `#left`.
  """
  use Phoenix.LiveView

  alias MishkaCmsCore.Dashboard.Board

  @impl true
  def mount(_params, session, socket) do
    new_socket =
      socket
      |> assign(current_user: session["current_user"], left: 0)
      |> Board.attach(
        event: session["event"],
        layout: session["layout"],
        context: session["context"]
      )

    {:ok, new_socket}
  end

  @impl true
  def handle_event("show", %{"store" => store}, socket),
    do: {:noreply, Board.put_context(socket, %{store: store})}

  def handle_event(_event, _params, socket), do: {:noreply, update(socket, :left, &(&1 + 1))}

  @impl true
  def handle_info(_message, socket), do: {:noreply, update(socket, :left, &(&1 + 1))}

  @impl true
  def render(assigns) do
    ~H"""
    <Board.controls board={@board} />
    <Board.library board={@board} />
    <Board.grid board={@board} current_user={@current_user} empty="No cards here." />
    <p id="left">{@left}</p>
    """
  end
end
