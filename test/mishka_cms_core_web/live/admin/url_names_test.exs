# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.UrlNamesTest do
  @moduledoc """
  A page's own short parameter names reach its gervaz table as its `url_state`
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`).
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Runtime.Redirect
  alias MishkaCmsCoreWeb.Live.Admin.UrlNames

  test "writes a query without empty values, in a stable order" do
    assert UrlNames.query(%{"q" => "", "view" => "board", "page" => "2", "x" => nil}) ==
             "page=2&view=board"
  end

  describe "a parameter of the table that has no name here" do
    # The sort stands for any of them: gervaz reads it under the prefix, as it does each other.
    @names [
      prefix: "redirects",
      filters: [:from_path],
      others: [sort: {"order", %{"newest" => "inserted_at:desc", "path" => "from_path:asc"}}],
      defaults: %{"order" => "path"}
    ]

    defp decode(params), do: UrlNames.decode(params, "/redirects", Redirect, @names)

    test "is read under the page's own name and words" do
      assert %{sort: [inserted_at: :desc]} = decode(%{"order" => "newest"})
      assert %{sort: [from_path: :asc]} = decode(%{})
    end

    test "reads as missing for a word the page did not name, and for no text" do
      for order <- ["inserted_at:desc", "archived"],
          do: assert(decode(%{"order" => order}).sort == [])

      assert %{sort: [from_path: :asc]} = decode(%{"order" => %{"a" => "b"}})
    end
  end
end
