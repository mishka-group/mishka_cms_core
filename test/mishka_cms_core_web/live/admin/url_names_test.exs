# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.UrlNamesTest do
  @moduledoc """
  A page's own short parameter names reach its gervaz table as its `url_state`
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`).
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Live.Admin.UrlNames

  test "writes a query without empty values, in a stable order" do
    assert UrlNames.query(%{"q" => "", "view" => "board", "page" => "2", "x" => nil}) ==
             "page=2&view=board"
  end
end
