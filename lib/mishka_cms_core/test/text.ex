# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Text do
  @moduledoc """
  Text helpers for a suite that reads what the CMS wrote, imported by `MishkaCmsCore.DataCase` and
  `MishkaCmsCore.ConnCase`.

  A message `MishkaCmsCore.Gettext` formats wraps each `{$name}` placeholder in Unicode bidi
  isolates (U+2066 to U+2069), so a right-to-left value reads the right way round in a
  left-to-right sentence (`MishkaCmsCore.Gettext.Interpolation`). They are invisible on a page but
  are characters of the string, so a test that compares the words compares `unmarked/1` of them,
  and a test about the marks themselves reads the string as it is.
  """

  @doc """
  `text` without its bidi isolates (`MishkaCmsCore.Localized.unmark/1`); anything that is not a
  string as it is.

      unmarked("Entry \\u20683\\u2069 is a second \\u2068404\\u2069 page.")
      #=> "Entry 3 is a second 404 page."
  """
  @spec unmarked(term()) :: term()
  def unmarked(text) when is_binary(text), do: MishkaCmsCore.Localized.unmark(text)
  def unmarked(other), do: other
end
