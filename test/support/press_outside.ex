# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PressOutside do
  @moduledoc "What a press on the shade of a window does, read from the page as the browser reads it."

  @doc """
  The `Phoenix.LiveView.JS` commands a press on `shade`, a CSS selector, runs on `html`: `[]` when
  the window stays.
  """
  @spec press_outside(String.t(), String.t()) :: [String.t()]
  def press_outside(html, shade) do
    page = LazyHTML.from_document(html)

    page
    |> LazyHTML.query(shade)
    |> LazyHTML.attribute("phx-click")
    |> Enum.flat_map(&ran(&1, page))
  end

  defp ran("[" <> _json = js, page), do: js |> JSON.decode!() |> Enum.flat_map(&run(&1, page))
  defp ran(_event, _page), do: ["push"]

  defp run(["exec", %{"attr" => attr, "to" => to}], page) do
    page |> LazyHTML.query(to) |> LazyHTML.attribute(attr) |> Enum.flat_map(&ran(&1, page))
  end

  defp run([name, _args], _page), do: [name]
end
