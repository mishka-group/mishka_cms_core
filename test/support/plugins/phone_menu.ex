# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.PhoneMenu do
  @moduledoc """
  Test plugin: one `sidebar:menus` entry under Plugins, "Desk", that sets `phone_menu`, with two
  pages under it ("Board" with "Live" under it, and "Rules") and a third, "Vault", that asks for a
  permission of its own. A rule's log (`/log`) is no entry and keeps "Rules" marked. "Rules" has an
  icon of its own.
  """
  use MishkaInstaller.Event.Hook, event: "sidebar:menus"

  alias MishkaCmsCore.Sidebar

  @root "/admin/dashboard/probe-desk"
  @desk "admin:dashboard:probe_desk"

  @items Sidebar.items!([
           %{
             key: "desk",
             label: "Desk",
             path: @root,
             group: "plugins",
             order: 60,
             permissions: [@desk],
             phone_menu: true
           },
           %{
             key: "desk.board",
             label: "Board",
             path: @root <> "/board",
             parent: "desk",
             order: 10,
             permissions: [@desk]
           },
           %{
             key: "desk.board.live",
             label: "Live",
             path: @root <> "/board/live",
             parent: "desk.board",
             permissions: [@desk]
           },
           %{
             key: "desk.rules",
             label: "Rules",
             path: @root <> "/rules",
             parent: "desk",
             order: 20,
             icon_path: "M4 6h16",
             permissions: [@desk]
           },
           %{
             key: "desk.log",
             label: "Log",
             path: @root <> "/log",
             nav: false,
             mark: "desk.rules",
             permissions: [@desk]
           },
           %{
             key: "desk.vault",
             label: "Vault",
             path: @root <> "/vault",
             parent: "desk",
             order: 30,
             permissions: ["admin:dashboard:probe_vault"]
           }
         ])

  @doc "The address of the Desk entry."
  def path, do: @root

  @impl true
  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
end
