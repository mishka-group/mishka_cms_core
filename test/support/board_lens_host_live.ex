# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.BoardLensHostLive do
  @moduledoc """
  An extension's admin page whose board has lenses and a card nobody can hide
  (`MishkaCmsCore.Dashboard.Board`), at an address of the router, since a lens is in the address. It
  has no `handle_params/3` of its own.
  """
  use Phoenix.LiveView

  alias MishkaCmsCore.Dashboard.Board

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      Board.attach(socket,
        event: "board_probe:cards",
        layout: "board_probe.lenses",
        lenses: [{"orders", "Orders"}, {"money", "Money"}, {"nothing", "Nothing"}],
        always: ["probe-stock"]
      )

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Board.controls board={@board} />
    <Board.lenses board={@board} />
    <Board.library board={@board} />
    <Board.grid board={@board} current_user={@current_user} />
    """
  end
end
