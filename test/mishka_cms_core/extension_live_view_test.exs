# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.ExtensionLiveViewTest do
  @moduledoc "What `use MishkaCmsCore.ExtensionLiveView` passes on to `Phoenix.LiveView`."
  use ExUnit.Case, async: true

  defmodule SecretLive do
    use MishkaCmsCore.ExtensionLiveView, log: false

    @impl true
    def render(assigns), do: ~H""
  end

  defmodule PlainLive do
    use MishkaCmsCore.ExtensionLiveView

    @impl true
    def render(assigns), do: ~H""
  end

  defmodule OtherLayoutLive do
    use MishkaCmsCore.ExtensionLiveView, layout: false

    @impl true
    def render(assigns), do: ~H""
  end

  test "a page with log: false logs none of its events" do
    assert %{log: false} = SecretLive.__live__()
  end

  test "a page without it is logged as LiveView logs one" do
    defmodule StockLive do
      use Phoenix.LiveView

      @impl true
      def render(assigns), do: ~H""
    end

    assert PlainLive.__live__().log == StockLive.__live__().log
  end

  test "every page keeps the admin's layout and hooks, whatever it was given" do
    stock = Map.take(PlainLive.__live__(), [:layout, :lifecycle])
    assert {MishkaCmsCore.Layouts, _app} = stock.layout

    assert Enum.any?(
             stock.lifecycle.mount,
             &match?(%{id: {MishkaCmsCore.Sidebar.PageGuard, _}}, &1)
           )

    for page <- [SecretLive, OtherLayoutLive],
        do: assert(Map.take(page.__live__(), [:layout, :lifecycle]) == stock)
  end
end
