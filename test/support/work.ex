# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Work do
  @moduledoc """
  How much work a call does in the calling process, counted in reductions instead of time.

  Reductions are the same on every run of the same code on the same data, whatever else the machine
  is doing, so a test can say a lookup does not scan its table (a scan of thousands of rows costs
  thousands of reductions, a lookup tens) without a wall-clock limit that a busy runner misses.
  """

  @doc "Runs `fun` and answers `{reductions the calling process spent in it, result}`."
  @spec reductions((-> result)) :: {non_neg_integer(), result} when result: term()
  def reductions(fun) do
    {:reductions, before} = Process.info(self(), :reductions)
    result = fun.()
    {:reductions, later} = Process.info(self(), :reductions)
    {later - before, result}
  end
end
