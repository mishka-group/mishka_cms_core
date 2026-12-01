# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.DiscoveryTest do
  @moduledoc """
  Discovery scans every configured domain at runtime, so the activity log adapts
  to whatever extensions are installed — no hardcoded resource/extension names.
  """
  use MishkaCmsCore.DataCase
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Activity.Discovery

  test "paper_trailed/0 includes the core Runtime resources" do
    pt = Discovery.paper_trailed()
    assert MishkaCmsCore.Runtime.Component in pt
    assert MishkaCmsCore.Runtime.Page in pt
  end

  test "every discovered resource's version exposes :sorted_versions (the guard holds)" do
    for resource <- Discovery.paper_trailed() do
      version = AshPaperTrail.Resource.Info.version_resource(resource)
      actions = version |> Ash.Resource.Info.actions() |> Enum.map(& &1.name)
      assert :sorted_versions in actions, "#{inspect(resource)} version lacks :sorted_versions"
    end
  end

  # This library ships no event log of its own, so naming one here could only name an extension's —
  # and standalone there are none, which made the previous `Code.ensure_loaded?` branches assert
  # nothing at all. What holds everywhere is the scan's contract; each extension asserts that ITS log
  # is found (see `MishkaDocument.ActivityDiscoveryTest`).
  test "event_logs/0 returns only AshEvents.EventLog resources" do
    for resource <- Discovery.event_logs() do
      assert AshEvents.EventLog in Spark.extensions(resource),
             "#{inspect(resource)} was discovered but is not an AshEvents.EventLog"
    end
  end

  test "the caches phase scans once at boot, so a later read checks no table" do
    assert Discovery in MishkaCmsCore.Supervision.children(:caches)

    Discovery.invalidate()
    assert Discovery.start_link([]) == :ignore

    assert table_checks(fn ->
             Discovery.paper_trailed()
             Discovery.event_logs()
           end) == []
  end

  test "invalidate/0 clears the memoized sets; recompute is stable" do
    before = Discovery.paper_trailed()
    assert :ok = Discovery.invalidate()
    assert Enum.sort(Discovery.paper_trailed()) == Enum.sort(before)
  end

  defp table_checks(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    event = repo.config()[:telemetry_prefix] ++ [:query]
    test = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      event,
      fn _event, _measure, %{query: sql}, _config ->
        if self() == test and sql =~ "to_regclass", do: send(test, {id, sql})
      end,
      nil
    )

    try do
      fun.()
      collect(id, [])
    after
      :telemetry.detach(id)
    end
  end

  defp collect(id, acc) do
    receive do
      {^id, sql} -> collect(id, [sql | acc])
    after
      0 -> acc
    end
  end
end
