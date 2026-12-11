# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.CorePageBeforeCreate do
  @moduledoc "Test plugin: reports `cms_core:page:before_create`'s meta to the `:__plugin_hook_probe__` process."
  use MishkaInstaller.Event.Hook, event: "cms_core:page:before_create"

  @impl true
  def call(changeset, meta) do
    if pid = Process.whereis(:__plugin_hook_probe__),
      do:
        send(
          pid,
          {:core_page_before_create, Ash.Changeset.get_attribute(changeset, :title), meta}
        )

    {:reply, changeset}
  end
end
