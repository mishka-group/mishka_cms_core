# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.LeaveHostLive do
  @moduledoc """
  An admin page that asks before it is left (`MishkaCmsCoreWeb.Live.Admin.Leave`), with an inline form
  whose id starts with `settings-` and a window. The last part of its address says what the page tells
  of its forms: `plain` nothing, `named` the parameters that draw them, `own` also what is typed, which
  it keeps itself.
  """
  use Phoenix.LiveView

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, Windows}

  @impl true
  def mount(%{"kind" => kind}, _session, socket) do
    new_socket =
      socket
      |> assign(kind: kind, tab: nil, typed: "", round: 0)
      |> Windows.attach(inline: ["settings-"], start_over: :round)
      |> Leave.attach(told(kind))

    {:ok, new_socket}
  end

  defp told("plain"), do: []
  defp told("named"), do: [params: ["tab", "new"]]

  defp told("own") do
    [
      params: ["tab"],
      changed?: &(&1.typed != ""),
      discarded: &assign(&1, :typed, "")
    ]
  end

  @impl true
  def handle_params(params, _uri, socket), do: {:noreply, assign(socket, :tab, params["tab"])}

  @impl true
  def handle_event("type", %{"text" => text}, socket),
    do: {:noreply, assign(socket, :typed, text)}

  def handle_event("window", _params, socket),
    do: {:noreply, Windows.open(socket, "price-window")}

  def handle_event("open", %{"to" => to}, socket), do: {:noreply, Leave.open(socket, to)}

  def handle_event("anew", _params, socket) do
    :ok = Leave.forget("settings-1")
    {:noreply, socket}
  end

  def handle_event("let_go", _params, socket), do: {:noreply, Leave.let_go(socket)}

  @impl true
  def handle_info({:form_dirty, "settings-" <> _id, _dirty?}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <p id="state">tab={@tab} typed={@typed} round={@round} windows={length(@open_windows)}</p>
    <Leave.guard changed?={Leave.changed?(assigns)} question={@question} back?={@kind != "own"} />
    <Ask.window question={@question} />
    """
  end
end
