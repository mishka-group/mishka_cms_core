# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.IsolatedTest do
  @moduledoc """
  `MishkaCmsCore.Isolated.run/4`: a function run in a peer BEAM of its own, whose crash, exception
  or delay comes back as `{:error, reason}` while the caller goes on. The suite runs every other
  call inline (`config/test.exs`), so the peer's own tests ask for one with `mode: :peer`; the
  inline mode answers as the peer does, and only a test build has it.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  # A peer that crashes is meant to: its own processes report it.
  @moduletag :capture_log

  alias MishkaCmsCore.Isolated

  defmodule Waiter do
    @moduledoc false
    def wait(test) do
      send(test, {:waiting, self()})
      receive do: (:never -> :ok)
    end
  end

  test "answers what the function returned" do
    assert run(String, :upcase, ["mishka"]) == {:ok, "MISHKA"}
  end

  test "runs the caller's own code, from its code path" do
    assert {:ok, %URI{host: "mishka.tools"}} =
             run(URI, :parse, ["https://mishka.tools/blog"])

    assert {:ok, "MishkaCmsCore.Isolated"} =
             run(Kernel, :inspect, [MishkaCmsCore.Isolated])
  end

  test "a function that raises is an error, and the caller goes on" do
    assert {:error, {:badarg, [_ | _]}} =
             run(String, :to_integer, ["not a number"])

    assert Process.alive?(self())
  end

  test "a peer that dies whole is an error, and the caller goes on" do
    assert {:error, _reason} = run(:erlang, :halt, [139])
    assert run(String, :upcase, ["after"]) == {:ok, "AFTER"}
  end

  test "past the timeout the peer is stopped and the answer is a timeout" do
    assert run(Process, :sleep, [5_000], timeout: 100) == {:error, :timeout}
  end

  test "the peer has the environment it is given, and not what it is told to drop" do
    System.put_env("MISHKA_ISOLATED_DROPPED", "yes")

    assert run(System, :get_env, ["MISHKA_ISOLATED_GIVEN"],
             env: [{~c"MISHKA_ISOLATED_GIVEN", ~c"given"}]
           ) == {:ok, "given"}

    assert run(System, :get_env, ["MISHKA_ISOLATED_DROPPED"],
             env: [{~c"MISHKA_ISOLATED_DROPPED", false}]
           ) == {:ok, nil}
  after
    System.delete_env("MISHKA_ISOLATED_DROPPED")
  end

  test "with nice, the peer runs that much below the caller's priority" do
    {ps, 0} = System.cmd("ps", ["-o", "nice=", "-p", System.pid()])
    caller = niceness(ps)

    assert {:ok, peer} = run(:os, :cmd, [~c"ps -o nice= -p $$"], nice: 10)
    assert niceness(peer) == min(caller + 10, 19)

    assert {:ok, same} = run(:os, :cmd, [~c"ps -o nice= -p $$"])
    assert niceness(same) == caller
  end

  test "without nice, or with 0, the peer is started as erl itself" do
    assert Isolated.exec(0) == Isolated.erl()
    assert {nice, [~c"-n", ~c"5", erl]} = Isolated.exec(5)
    assert List.to_string(nice) in ["/usr/bin/nice", "/bin/nice"]
    assert erl == Isolated.erl()
  end

  test "starts the Erlang of the caller's own ERTS, whatever is on PATH" do
    erl = List.to_string(Isolated.erl())

    assert File.regular?(erl)
    assert String.starts_with?(erl, List.to_string(:code.root_dir()))
    assert erl =~ "erts-#{:erlang.system_info(:version)}"
  end

  describe "inline, in a test build" do
    test "the suite's config runs a call in the caller's own BEAM; mode: :peer keeps a peer" do
      assert Isolated.run(:os, :getpid, []) == {:ok, :os.getpid()}
      assert {:ok, pid} = run(:os, :getpid, [])
      refute pid == :os.getpid()
    end

    test "the call's mode wins over the config" do
      assert Isolated.mode([], [mode: :inline], true) == :inline
      assert Isolated.mode([mode: :peer], [mode: :inline], true) == :peer
      assert Isolated.mode([mode: :inline], [], true) == :inline
      assert Isolated.mode([], [], true) == :peer
    end

    test "answers what the function returned, as a peer does" do
      for mode <- [:peer, :inline] do
        assert Isolated.run(String, :upcase, ["mishka"], mode: mode) == {:ok, "MISHKA"}

        assert {:ok, %URI{host: "mishka.tools"}} =
                 Isolated.run(URI, :parse, ["https://mishka.tools/blog"], mode: mode)
      end
    end

    test "a raise, an exception, a throw and an exit are the errors a peer answers" do
      for mode <- [:peer, :inline] do
        assert {:error, {:badarg, [_ | _]}} =
                 Isolated.run(String, :to_integer, ["not a number"], mode: mode)

        assert {:error, {%RuntimeError{message: "broken"}, [_ | _]}} =
                 Isolated.run(:erlang, :error, [%RuntimeError{message: "broken"}], mode: mode)

        assert {:error, {{:nocatch, :ball}, [_ | _]}} =
                 Isolated.run(:erlang, :throw, [:ball], mode: mode)

        assert Isolated.run(:erlang, :exit, [:gone], mode: mode) == {:error, :gone}
        assert Process.alive?(self())
      end
    end

    test "past the timeout the inline process is killed and the answer is a timeout, as a peer's" do
      assert Isolated.run(Waiter, :wait, [self()], mode: :inline, timeout: 100) ==
               {:error, :timeout}

      assert_received {:waiting, pid}
      refute Process.alive?(pid)

      assert run(Process, :sleep, [5_000], timeout: 100) == {:error, :timeout}
    end
  end

  describe "outside a test build" do
    test "every call starts a peer, whatever the config or the call asks" do
      for opts <- [[], [mode: :inline], [mode: :peer]], config <- [[], [mode: :inline]] do
        assert Isolated.mode(opts, config, false) == :peer
      end
    end

    test "a configured inline mode is ignored with one warning at boot" do
      log =
        capture_log(fn -> assert Isolated.warn_ignored_mode([mode: :inline], false) == :ok end)

      assert log =~ "ignored outside a test build"
      assert capture_log(fn -> Isolated.warn_ignored_mode([mode: :inline], true) end) == ""
      assert capture_log(fn -> Isolated.warn_ignored_mode([], false) end) == ""
    end
  end

  defp niceness(output), do: output |> to_string() |> String.trim() |> String.to_integer()

  defp run(module, function, args, opts \\ []),
    do: Isolated.run(module, function, args, [mode: :peer] ++ opts)
end
