# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.StillHostLive do
  @moduledoc "An admin page under the core's hook with no `handle_info/2` at all."
  use Phoenix.LiveView

  on_mount MishkaCmsCore.Layouts.Nav

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.link :for={language <- @admin_languages} id={"menu-#{language}"} href="#">{language}</.link>
    <p id="still">Still</p>
    """
  end
end
