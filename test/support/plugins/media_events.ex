# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.MediaEvents do
  @moduledoc """
  Test plugins on the media events: each reports `{:media_event, action, id, meta}` to the
  `:__media_event_probe__` process. `probes/0` lists them with their events.
  """

  @actions [:form_upload, :replace, :destroy, :unarchive, :purge]

  @doc "Each probe module and the event it listens on."
  def probes, do: for(action <- @actions, do: {probe(action), event(action)})

  @doc false
  def event(action), do: "cms_core:media:after_#{action}"

  @doc false
  def report(action, record, meta) do
    if pid = Process.whereis(:__media_event_probe__),
      do: send(pid, {:media_event, action, record.id, meta})

    {:reply, record}
  end

  defp probe(action), do: Module.concat(__MODULE__, Macro.camelize(to_string(action)))
end

for action <- [:form_upload, :replace, :destroy, :unarchive, :purge] do
  defmodule Module.concat(
              MishkaCmsCore.Test.Plugins.MediaEvents,
              Macro.camelize(to_string(action))
            ) do
    @moduledoc false
    @action action
    use MishkaInstaller.Event.Hook, event: "cms_core:media:after_#{action}"

    @impl true
    def call(record, meta),
      do: MishkaCmsCore.Test.Plugins.MediaEvents.report(@action, record, meta)
  end
end
