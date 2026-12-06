# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.FakeClock do
  @moduledoc """
  A clock a test moves by hand, so a render's measured time is exactly what the test spent in it.

  Time is per process, in native units, and starts at zero in each process. `install/0` makes the
  `MishkaCmsCore.Runtime.RenderMetrics` clocks of the calling process read it, `spin/1` is what a
  template calls to "take" `us` microseconds, and `handle_compile/4` advances it by the real
  duration of a lazy module build, as wall time would have, so the tests can show the build is left
  out of the numbers.

  A LiveView renders in its own process: call `install/0` from its `mount/3`.
  """

  alias MishkaCmsCore.Runtime.RenderMetrics

  @key :mishka_cms_test_fake_clock
  @compile_event [:mishka_cms, :runtime, :handlers, :module_compiler, :stop]

  @doc "Makes the render clocks of this process read the fake clock."
  @spec install() :: :ok
  def install do
    Process.put(@key, now())
    RenderMetrics.put_clock(&now/0)
  end

  @doc """
  Installs it in the calling test process and, until the test ends, advances the fake time of any
  process by the real duration of a module build it runs.
  """
  @spec setup() :: :ok
  def setup do
    id = {__MODULE__, make_ref()}
    :ok = install()
    :ok = :telemetry.attach(id, @compile_event, &__MODULE__.handle_compile/4, nil)
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(id) end)
  end

  @doc "The fake time of this process, in native units."
  @spec now() :: integer()
  def now, do: Process.get(@key, 0)

  @doc "Moves the fake time of this process on by `us` microseconds and answers `us`."
  @spec spin(non_neg_integer()) :: non_neg_integer()
  def spin(us) do
    advance(System.convert_time_unit(us, :microsecond, :native))
    us
  end

  @doc false
  def handle_compile(_event, %{duration: native}, _metadata, _config) do
    if Process.get(@key), do: advance(native)
    :ok
  end

  defp advance(native) do
    Process.put(@key, now() + native)
    :ok
  end
end
