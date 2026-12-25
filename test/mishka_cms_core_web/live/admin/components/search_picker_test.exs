# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.SearchPickerTest do
  @moduledoc """
  `SearchPicker.from_list/4`: an option is found by the words it shows, whether its label is a plain
  name or a message with invisible bidi marks round the name.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Live.Admin.Components.SearchPicker

  @options [
    %{id: "acme", label: "\u2068Acme\u2069 (inactive)", sub: "acme.example"},
    %{id: "zahra", label: "\u2068زهرة\u2069 (غير نشط)", sub: nil},
    %{id: "bravo", label: "Bravo", sub: "bravo.example"}
  ]

  for {{typed, id}, at} <-
        Enum.with_index([
          {"Acme (inactive)", "acme"},
          {"acme (IN", "acme"},
          {" \u2068Acme\u2069 (inactive) ", "acme"},
          {"زهرة (غير نشط)", "zahra"},
          {"\u2068Bravo\u2069", "bravo"},
          {"bravo.example", "bravo"}
        ]) do
    test "finds an option by what it shows (#{at})" do
      assert {:ok, {[%{id: unquote(id)}], false}} =
               SearchPicker.from_list(@options, unquote(typed), 0, 20)
    end
  end

  test "every option answers an empty search, a page at a time, and other words find none" do
    assert {:ok, {[%{id: "acme"}, %{id: "zahra"}], true}} =
             SearchPicker.from_list(@options, "", 0, 2)

    assert {:ok, {[%{id: "bravo"}], false}} = SearchPicker.from_list(@options, "", 2, 2)
    assert {:ok, {[], false}} = SearchPicker.from_list(@options, "Acme (active)", 0, 20)
  end
end
