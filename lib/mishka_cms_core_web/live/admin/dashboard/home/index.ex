# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc false
  use MishkaCmsCore.ExtensionLiveView

  alias MishkaCmsCore.Accounts.Helper
  alias MishkaCmsCore.Accounts.SecondFactor
  alias MishkaCmsCore.Dashboard.Board
  alias MishkaCmsCore.Localized

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Dashboard"))
      |> assign(two_step_reminder?: SecondFactor.reminded?(socket.assigns.current_user))
      |> Board.attach()

    {:ok, new_socket}
  end

  # The admin chrome's own hooks pass their messages through, so the board must tolerate anything.
  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @doc false
  def greeting(user) do
    name = own_name(user) || role_name(user)

    case Time.utc_now().hour do
      h when h < 12 -> gettext("Good morning, {$name}", name: name)
      h when h < 18 -> gettext("Good afternoon, {$name}", name: name)
      _ -> gettext("Good evening, {$name}", name: name)
    end
  end

  # A MASTER SEES EVERY SITE, a site's admin only their own, as `role_name/1` decides.
  @doc false
  def subtitle(%{site_id: nil}), do: gettext("Everything across your sites, at a glance.")
  def subtitle(_site_admin), do: gettext("Everything on your site, at a glance.")

  @doc false
  def date_str, do: Localized.date(Date.utc_today(), :full)

  # Nothing for an account without a name.
  defp own_name(%{name: name}) when is_binary(name) do
    case String.trim(name) do
      "" -> nil
      name -> name
    end
  end

  defp own_name(_no_name), do: nil

  # A user with no site_id is the master (sees every site); "admin" is said to who holds the whole
  # dashboard of their site; anybody else, staff with a few permissions too, is greeted without a role.
  defp role_name(%{site_id: nil}), do: gettext("master")

  defp role_name(%{site_id: _site} = user) do
    if Helper.full_admin?(user, :dashboard), do: gettext("admin"), else: gettext("there")
  end

  defp role_name(_nobody), do: gettext("there")
end
