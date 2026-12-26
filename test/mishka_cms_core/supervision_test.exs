# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.SupervisionTest do
  @moduledoc """
  What the core starts itself and what it hands the host. `MishkaCmsCore.Application` starts
  `MishkaCmsCore.PubSub` (no test helper or host starts it), and `MishkaCmsCore.Supervision` lists
  the rest in the three phases a host places around its repo and endpoint — which this suite's
  harness starts exactly as a host does.
  """
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Runtime.Handlers
  alias MishkaCmsCore.Runtime.States
  alias MishkaCmsCore.Supervision

  describe "MishkaCmsCore.PubSub" do
    # `Phoenix.PubSub` registers its registry under the name and supervises it, with its adapter,
    # under `<name>.Supervisor` — the process a parent supervisor holds.
    test "is started by the core's application, not by the test harness" do
      assert is_pid(Process.whereis(MishkaCmsCore.PubSub))

      pubsub = Process.whereis(MishkaCmsCore.PubSub.Supervisor)

      assert pubsub in pids_of(MishkaCmsCore.Supervisor)
      refute pubsub in pids_of(MishkaCmsCore.TestSupervisor)
    end
  end

  describe "children/1" do
    # `SiteState` loads the sites as it starts, and a site's kept bundles go into `AssetsState`.
    test ":caches lists the Activity log's source scan and the request caches, in start order" do
      assert Supervision.children(:caches) == [
               MishkaCmsCore.Activity.Discovery,
               States.AssetsState,
               States.SiteState,
               States.SettingsState,
               States.TranslationsState,
               States.RedirectsState,
               States.ViewerState,
               States.RateLimitState
             ]
    end

    test ":engine lists the metadata states and the runtime compiler, in start order" do
      assert Enum.map(Supervision.children(:engine), &id/1) == [
               States.WebRunTimeMetaDataState,
               States.CompileFailureState,
               Handlers.CompileGate,
               MishkaCms.ModuleCompilerHandlerRegistry,
               Handlers.ModuleCompilerHandlerPartition,
               MishkaCmsCore.Runtime.TaskSupervisor
             ]
    end

    test ":boot is empty in a test run and BootHandler otherwise" do
      assert Supervision.children(:boot) == []

      Application.put_env(:mishka_cms_core, :env_test?, false)
      on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)

      assert Supervision.children(:boot) == [Handlers.BootHandler]
    end

    test "every child is a valid child spec, and no two phases share an id" do
      ids = Enum.flat_map([:caches, :engine], &Supervision.children/1) |> Enum.map(&id/1)

      assert ids == Enum.uniq(ids)
    end

    test "the harness runs :caches and :engine, as a host does" do
      running = ids_of(MishkaCmsCore.TestSupervisor)

      # The source scan runs once and answers `:ignore`, so it is never a running child.
      once = [MishkaCmsCore.Activity.Discovery]

      for child <- Supervision.children(:caches) ++ Supervision.children(:engine),
          child not in once do
        assert id(child) in running, "#{inspect(id(child))} is not supervised"
      end
    end

    # Children stop in the reverse of the order they start in, and jobs read settings.
    test "the harness starts Oban after the caches, so its jobs have them to their end" do
      # The newest child first.
      started_later = Enum.take_while(ids_of(MishkaCmsCore.TestSupervisor), &(&1 != Oban))

      for cache <- Supervision.children(:caches) do
        refute id(cache) in started_later, "#{inspect(id(cache))} starts after Oban"
      end
    end
  end

  defp ids_of(supervisor),
    do: for({id, _pid, _type, _modules} <- Supervisor.which_children(supervisor), do: id)

  defp pids_of(supervisor),
    do: for({_id, pid, _type, _modules} <- Supervisor.which_children(supervisor), do: pid)

  defp id(child), do: Supervisor.child_spec(child, []).id
end
