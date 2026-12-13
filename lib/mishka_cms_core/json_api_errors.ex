# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.JsonApiErrors do
  @moduledoc """
  What a JSON:API error says, as plain text.

  A validation's message is written once, with `dgettext/3`, for the admin page and the API both:
  "That layout is not one this site can use.", "Its Arabic translation is still live, …". On a page
  each value in it is wrapped in bidi isolates (U+2066 to U+2069) by
  `MishkaCmsCore.Gettext.Interpolation`, so a right-to-left value reads the right way round in a
  left-to-right sentence. An API client or an agent reads the same marks as characters of the
  value, so they are taken out here, where AshJsonApi turns the error into its answer, and the page
  keeps them.

  Every domain with JSON:API routes names it, core's and an extension's alike:

      json_api do
        error_handler {MishkaCmsCore.JsonApiErrors, :plain, []}
      end

  See `MishkaCmsCore.Localized.unmark/1`.
  """

  @doc """
  `error` with its `detail` and `title` taken out of their bidi isolates
  (`MishkaCmsCore.Localized.unmark/1`). Anything else in it is kept as it is. AshJsonApi calls it
  for each error of an answer, with a `context` of the domain and resource.

      plain(%AshJsonApi.Error{detail: "That \\u2068layout\\u2069 is not one this site can use."}, %{})
      #=> %AshJsonApi.Error{detail: "That layout is not one this site can use."}
  """
  @spec plain(AshJsonApi.Error.t(), map()) :: AshJsonApi.Error.t()
  def plain(%AshJsonApi.Error{} = error, _context) do
    %{error | detail: unmarked(error.detail), title: unmarked(error.title)}
  end

  defp unmarked(text) when is_binary(text), do: MishkaCmsCore.Localized.unmark(text)
  defp unmarked(not_text), do: not_text
end
