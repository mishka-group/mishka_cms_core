# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.PanelHostLive do
  @moduledoc false
  use Phoenix.LiveView

  alias MishkaCmsCoreWeb.Live.Admin.Panel

  @impl true
  def mount(_params, %{"answers" => answers}, socket) do
    read = fn -> Agent.get_and_update(answers, fn [next | rest] -> {next, rest} end) end
    {:ok, Panel.read(socket, :runs, read)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Panel.panel :let={runs} async={@runs} key={:runs}>
      <p id="runs">{Enum.join(runs, ",")}</p>
    </Panel.panel>
    """
  end
end

defmodule MishkaCmsCoreWeb.Live.Admin.PanelTest do
  @moduledoc """
  A block reads by itself after the page connects: a skeleton while it reads, its value once read,
  and when the read fails a sentence with "Try again", which reads again in place.
  """
  use MishkaCmsCore.ConnCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias MishkaCmsCoreWeb.Live.Admin.{Panel, PanelHostLive}

  defp open(conn, answers) do
    {:ok, agent} = Agent.start_link(fn -> answers end)
    live_isolated(conn, PanelHostLive, session: %{"answers" => agent})
  end

  test "a read that works shows the skeleton first, then the value", %{conn: conn} do
    {:ok, view, html} = open(conn, [{:ok, ["a", "b"]}])

    assert html =~ "panel-runs-loading"
    assert render_async(view) =~ "a,b"
    refute has_element?(view, "[data-testid=panel-runs-loading]")
  end

  test "a failing read shows Try again, which reads again", %{conn: conn} do
    test_pid = self()
    handler = "panel-test-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      Panel.retried_event(),
      fn _event, measurements, metadata, _ ->
        send(test_pid, {:retried, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    {view, log} =
      with_log(fn ->
        {:ok, view, _html} = open(conn, [{:error, :timeout}, {:ok, ["c"]}])
        render_async(view)
        view
      end)

    assert log =~ "could not read runs: :timeout"
    assert has_element?(view, "[data-testid=panel-runs-error]", "This part could not be read.")

    view |> element("[data-testid=panel-runs-retry]") |> render_click()
    assert_receive {:retried, %{count: 1}, %{page: PanelHostLive, key: :runs}}

    assert render_async(view) =~ "c"
    refute has_element?(view, "[data-testid=panel-runs-error]")
  end
end
