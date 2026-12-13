# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.JsonApiErrorsTest do
  @moduledoc """
  A JSON:API error's words are plain text: the bidi isolates a page puts round a value are taken out
  of its `detail` and `title`, and nothing else of it changes.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.JsonApiErrors

  @isolates ["\u2066", "\u2067", "\u2068", "\u2069"]

  test "detail and title lose their isolates, the rest of the error is kept" do
    error = %AshJsonApi.Error{
      code: "invalid_attribute",
      title: "\u2066Invalid\u2069",
      detail: "That \u2068layout\u2069 is not one this site can use.",
      meta: %{label: "\u2068layout\u2069"},
      status_code: 400
    }

    plain = JsonApiErrors.plain(error, %{domain: MishkaCmsCore.Runtime, resource: nil})

    assert plain.detail == "That layout is not one this site can use."
    assert plain.title == "Invalid"
    refute String.contains?(plain.detail <> plain.title, @isolates)
    assert %{plain | detail: error.detail, title: error.title} == error
  end

  test "an error with no detail or title keeps what it has" do
    error = %AshJsonApi.Error{code: "something_went_wrong"}

    assert JsonApiErrors.plain(error, %{}) == error
  end

  test "the core's JSON:API domains name it as their error handler" do
    for domain <- [MishkaCmsCore.Runtime, MishkaCmsCore.Accounts] do
      assert AshJsonApi.Domain.Info.error_handler(domain) == {JsonApiErrors, :plain, []}
    end
  end
end
