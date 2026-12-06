# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.SlowestFormatter do
  @moduledoc """
  An ExUnit formatter that prints, when the run ends, the slowest test modules (the sum of their
  tests' times) and the slowest tests, beside `ExUnit.CLIFormatter`.

  `mix test --slowest` and `--slowest-modules` print the same lists but turn on trace mode, which
  runs one module at a time, so the async modules no longer run together, and lifts every test's
  timeout. This formatter only listens, so the run is timed as it really goes.

      ExUnit.configure(formatters: [ExUnit.CLIFormatter, MishkaCmsCore.Test.SlowestFormatter])
  """

  use GenServer

  @count 20

  @impl true
  def init(_opts), do: {:ok, []}

  @impl true
  def handle_cast({:test_finished, %ExUnit.Test{state: nil} = test}, timings) do
    timing = %{
      module: test.module,
      name: test.name,
      file: Path.relative_to_cwd(test.tags.file),
      line: test.tags.line,
      time: test.time
    }

    {:noreply, [timing | timings]}
  end

  def handle_cast({:suite_finished, _times}, timings) do
    IO.puts(["\nSlowest #{@count} modules, the sum of their tests:\n" | modules(timings)])
    IO.puts(["\nSlowest #{@count} tests:\n" | tests(timings)])
    {:noreply, timings}
  end

  def handle_cast(_event, timings), do: {:noreply, timings}

  defp modules(timings) do
    timings
    |> Enum.group_by(&{&1.module, &1.file}, & &1.time)
    |> Enum.map(fn {{module, file}, times} -> {Enum.sum(times), length(times), module, file} end)
    |> Enum.sort(:desc)
    |> Enum.take(@count)
    |> Enum.map(fn {time, tests, module, file} ->
      "  #{ms(time)}  #{inspect(module)}, #{count(tests)} [#{file}]\n"
    end)
  end

  defp tests(timings) do
    timings
    |> Enum.sort_by(& &1.time, :desc)
    |> Enum.take(@count)
    |> Enum.map(fn timing ->
      "  #{ms(timing.time)}  #{timing.name} [#{timing.file}:#{timing.line}]\n"
    end)
  end

  defp count(1), do: "1 test"
  defp count(tests), do: "#{tests} tests"

  defp ms(microseconds), do: :io_lib.format("~10.1fms", [microseconds / 1000])
end
