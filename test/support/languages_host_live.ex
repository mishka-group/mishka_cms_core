# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.LanguagesHostLive do
  @moduledoc """
  An admin page under the core's hook that shows the site's languages and hears of their changes from
  `MishkaCmsCore.Layouts.Nav`. At `?broken=true` what it does then finds no clause of its own.
  """
  use Phoenix.LiveView

  on_mount MishkaCmsCore.Layouts.Nav

  alias MishkaCmsCore.Runtime.Languages

  @impl true
  def mount(params, session, socket) do
    new_socket = assign(socket, site_id: session["current_site"].id, broken: params["broken"])
    {:ok, read(new_socket)}
  end

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:site_languages_changed, changed}, socket) do
    :ok = whole(socket.assigns.broken)
    new_socket = socket |> read() |> assign(:heard, changed)
    {:noreply, new_socket}
  end

  defp whole(nil), do: :ok

  defp read(%{assigns: %{site_id: site_id}} = socket),
    do: assign(socket, languages: Languages.site(site_id), heard: nil)

  @impl true
  def render(assigns) do
    ~H"""
    <.link :for={language <- @admin_languages} id={"menu-#{language}"} href="#">{language}</.link>
    <p id="site-languages" data-heard={@heard}>{Enum.join(@languages, " ")}</p>
    """
  end
end
