# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PageParts.OwnTabs do
  @moduledoc false
  def call(%{page: "test.record", kind: :tab, parts: parts} = data) do
    own = [
      %{key: "overview", label: "Overview", order: 10, render: {__MODULE__, :draw}},
      %{
        key: "runs",
        label: "Runs",
        order: 20,
        render: {__MODULE__, :draw},
        count: {__MODULE__, :runs}
      }
    ]

    {:reply, %{data | parts: parts ++ own}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: Phoenix.HTML.raw("<p>#{assigns.part.label}</p>")
  def runs(%{runs: runs}), do: runs
  def runs(_record), do: nil
end

defmodule MishkaCmsCore.Test.PageParts.ExtraTabs do
  @moduledoc false
  def call(%{page: "test.record", kind: :tab, parts: parts} = data) do
    mine = [
      %{
        key: "extra.seo",
        label: "SEO",
        order: 15,
        permissions: ["admin:dashboard:extra"],
        render: {MishkaCmsCore.Test.PageParts.OwnTabs, :draw}
      },
      %{key: "extra.notes", label: "Notes", order: 90, render: {__MODULE__, :draw}},
      %{key: "overview", label: "Taken", order: 1, render: {__MODULE__, :draw}},
      %{key: "extra.broken", label: "Broken", order: 5},
      %{key: "", label: "No key", render: {__MODULE__, :draw}},
      %{
        key: "extra.hidden",
        label: "Hidden",
        render: {__MODULE__, :draw},
        shown?: {__MODULE__, :never}
      },
      :not_a_part
    ]

    {:reply, %{data | parts: parts ++ mine}}
  end

  def call(%{page: "test.record", kind: :header_action, parts: parts} = data) do
    action = %{key: "extra.ping", label: "Ping", handle: {__MODULE__, :ping}}
    {:reply, %{data | parts: parts ++ [action]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: Phoenix.HTML.raw("<p>#{assigns.part.label}</p>")
  def never(_context), do: false
  def ping(socket, %{"n" => n}), do: Map.put(socket, :pinged, n)
end

defmodule MishkaCmsCoreWeb.Live.Admin.PagePartsTest do
  @moduledoc """
  A page asks `"dashboard:page_parts"` for the parts of one slot: its own first, then another
  extension's, each gated by its permissions, and a malformed one dropped.
  """
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCore.Test.PageParts.{ExtraTabs, OwnTabs}
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @event PageParts.event()
  @full %{site_id: nil, permissions: [%{name: "*"}]}
  @bare %{site_id: nil, permissions: [%{name: "admin:dashboard:other"}]}

  setup do
    Installer.register!(OwnTabs, @event, %{priority: 10})
    Installer.register!(ExtraTabs, @event, %{priority: 60})

    test_pid = self()
    handler = "page-parts-test-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      PageParts.asked_event(),
      fn _event, measurements, metadata, _config ->
        send(test_pid, {:asked, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    :ok
  end

  defp tabs(actor) do
    {parts, _log} =
      with_log(fn -> PageParts.all("test.record", :tab, %{actor: actor, site_id: nil}) end)

    parts
  end

  test "a plugin's tab is listed beside the page's own, in their order" do
    assert ["overview", "extra.seo", "runs", "extra.notes"] = Enum.map(tabs(@full), & &1.key)
    assert_receive {:asked, %{count: 4, dropped: 3}, %{page: "test.record", kind: :tab}}
  end

  test "the page's own part keeps its key: a plugin's part with the same key is dropped" do
    assert %{label: "Overview"} = PageParts.find(tabs(@full), "overview")
  end

  test "a part is gated by its permissions, and nobody sees no part" do
    refute PageParts.find(tabs(@bare), "extra.seo")
    assert PageParts.find(tabs(@bare), "extra.notes")
    assert tabs(nil) == []
  end

  test "a malformed part is dropped and logged, and a hidden one is not listed" do
    log = capture_log(fn -> PageParts.all("test.record", :tab, %{actor: @full}) end)

    assert log =~ "extra.broken"
    assert log =~ "not_a_part"
    refute PageParts.find(tabs(@full), "extra.hidden")
  end

  test "an unknown tab in the address falls back to the first tab" do
    parts = tabs(@full)

    assert %{key: "runs"} = PageParts.pick(parts, "runs")
    assert %{key: "overview"} = PageParts.pick(parts, "nope")
    assert %{key: "overview"} = PageParts.pick(parts, nil)
  end

  test "a tab counts its record, and an action is handled by its plugin" do
    runs = PageParts.find(tabs(@full), "runs")
    assert PageParts.count(runs, %{runs: 7}) == 7
    assert PageParts.count(PageParts.find(tabs(@full), "overview"), %{}) == nil

    actions = PageParts.all("test.record", :header_action, %{actor: @full})
    assert %{pinged: "3"} = PageParts.handle(actions, "extra.ping", %{}, %{"n" => "3"})
    assert PageParts.handle(actions, "extra.gone", %{}, %{}) == %{}
  end

  test "a page with no plugin of its own gets nothing" do
    assert PageParts.all("test.nothing", :tab, %{actor: @full}) == []
  end
end

defmodule MishkaCmsCore.Test.PagePartsCaseTest do
  @moduledoc "The contract case proves a well-made plugin with one `use` line."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaCmsCore.Test.PageParts.ExtraTabs,
    page: "test.record",
    kind: :header_action
end
