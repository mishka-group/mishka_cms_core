# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc false
  use MishkaCmsCore.ExtensionLiveView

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
    name = role_name(user)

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

  # A user with no site_id is the master (sees every site); one bound to a site is a tenant admin;
  # anybody else is greeted without a role.
  defp role_name(%{site_id: nil}), do: gettext("master")
  defp role_name(%{site_id: site_id}) when not is_nil(site_id), do: gettext("admin")
  defp role_name(_nobody), do: gettext("there")
end
