# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.StaffMenu do
  @moduledoc """
  Test plugin: one `sidebar:menus` entry under Plugins, "Depot", whose entries each ask for a
  permission of their own (`permission/1`). "Goods" has "Shelf" and "Batches" under it, between
  "Desk" and "Staff", so somebody can hold a child and not its parent.
  """
  use MishkaInstaller.Event.Hook, event: "sidebar:menus"

  alias MishkaCmsCore.Sidebar

  @root "/admin/dashboard/probe-depot"
  @area "admin:dashboard:probe_depot"

  @items Sidebar.items!([
           %{
             key: "depot",
             label: "Depot",
             path: @root,
             group: "plugins",
             order: 70,
             permissions: ["#{@area}:desk", "#{@area}:shelf"],
             phone_menu: true
           }
           | for {name, parent, order} <- [
                   {"desk", "depot", 10},
                   {"goods", "depot", 20},
                   {"shelf", "depot.goods", 90},
                   {"batches", "depot.goods", 80},
                   {"staff", "depot", 30}
                 ] do
               %{
                 key: "depot.#{name}",
                 label: String.capitalize(name),
                 path: "#{@root}/#{name}",
                 parent: parent,
                 order: order,
                 permissions: ["#{@area}:#{name}"]
               }
             end
         ])

  @doc "The path of the entry `name`."
  @spec path(String.t()) :: String.t()
  def path(name), do: "#{@root}/#{name}"

  @doc "The permission the entry `name` asks for."
  @spec permission(String.t()) :: String.t()
  def permission(name), do: "#{@area}:#{name}"

  @impl true
  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
end
