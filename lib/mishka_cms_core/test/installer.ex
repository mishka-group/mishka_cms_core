# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Installer do
  @moduledoc """
  `mishka_installer` plugins in a test run: wait until a list of them is live, register one for the
  length of a test, and sweep away the test plugins an earlier run left registered.

  ## Waiting for plugins

  A plugin registers from its own `handle_continue`, once `mishka_installer` says it is ready — and
  on a slow boot, such as the first run after a recompile, it is not ready yet, so the plugin tries
  again a second later. By then the first tests have run against events that do not have it: the
  mail provider is not found, and every test that sends an email fails, once, and passes on the next
  run. `await/2` makes the run start after that second instead of during it.

      MishkaCmsCore.Test.Installer.await(MishkaCmsCore.Application.plugins())

  A plugin is live once the module its event is compiled to runs it: that module is what
  `MishkaInstaller.Event.Hook.call/3` runs. Its record saying `:started` is not enough — the record
  is on disk and says so from the last run, while this run's boot (`Event.start/1`) only queues the
  event's rebuild, and `MishkaInstaller.Event.EventHandler` builds it later. So `await/2` reads each
  plugin's compiled event, and for those not in it yet waits on the handler's broadcast that it
  rebuilt one, then reads again. It subscribes before the first read, so a rebuild in between is not
  missed.

  ## A plugin for one test

  `register!/2` registers a module on an event exactly as an extension registers one, rebuilds the
  event with it, and unregisters it when the test exits. The compiled event is global, so a test
  using it is `async: false`.

  ## Plugins that outlived their run

  `mishka_installer` keeps registrations in Mnesia, which is on disk and survives the run that made
  them — so a suite killed part-way (a crash, a Ctrl-C, a timeout) leaves its plugin registered, and
  every later run boots with it live. That is invisible and it changes unrelated suites: a leftover
  `builder:components` plugin puts an extra card in the palette, and a test asserting on one card
  sees two. `sweep!/1` unregisters every plugin whose module name starts with one of the prefixes
  given — a project's own test plugins only, since a real plugin belongs to whoever installed it.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias MishkaInstaller.Event.{Event, EventHandler, ModuleStateCompiler}

  @doc "Waits until the compiled event of every plugin in `plugins` runs it."
  @spec await([module()], timeout()) :: :ok
  def await(plugins, timeout \\ :timer.seconds(30)) do
    MishkaInstaller.subscribe("event")

    plugins
    |> Enum.reject(&live?/1)
    |> wait(timeout)

    MishkaInstaller.unsubscribe("event")
    flush()
  end

  @doc """
  Registers `module` as a started plugin of `event` and rebuilds the event, for the length of the
  calling test.

  `attrs` overrides the record's own fields, the way a plugin's `initial:` and its OTP app would:
  `%{extension: :my_app, priority: 10, extra: [%{label: "Mine"}], status: :stopped}`.
  """
  @spec register!(module(), String.t(), map()) :: :ok
  def register!(module, event, attrs \\ %{}) do
    record =
      Map.merge(
        %{name: module, event: event, extension: :mishka_installer, status: :started},
        attrs
      )

    {:ok, _} = Event.write(record)

    :ok = EventHandler.do_compile(event, :start, false)

    on_exit(fn -> Event.unregister(:name, module, false) end)
    :ok
  end

  @doc """
  Unregisters every plugin whose module name (`"Elixir.My.Test.Plugins.Probe"`) starts with one of
  `prefixes`.
  """
  @spec sweep!([String.t()]) :: :ok
  def sweep!(prefixes) do
    for event <- List.wrap(Event.get()),
        String.starts_with?(to_string(event.name), prefixes) do
      Event.unregister(:name, event.name, false)
    end

    :ok
  end

  # The module `Hook.call/3` runs for the plugin's event has the plugin in its chain, and runs the
  # chain: a chain with a plugin that is not loaded runs none of them.
  defp live?(plugin) do
    case ModuleStateCompiler.event_module(plugin.config(:__event__)) do
      nil ->
        false

      module ->
        module.mode() == :ok and Enum.any?(module.initialize().plugins, &(&1.name == plugin))
    end
  end

  defp wait([], _timeout), do: :ok

  defp wait(waiting, timeout) do
    receive do
      %{channel: "event", status: :cluster_recompile} ->
        waiting |> Enum.reject(&live?/1) |> wait(timeout)
    after
      timeout -> raise "these plugins never joined their event: #{inspect(waiting)}"
    end
  end

  defp flush do
    receive do
      %{channel: "event"} -> flush()
    after
      0 -> :ok
    end
  end
end
