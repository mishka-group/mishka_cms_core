# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.ConfirmNamesTest do
  @moduledoc """
  The box a runtime table asks before it archives, restores or deletes says which record it is, by
  the name its row shows, or how many rows are picked.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaCmsCore.Runtime.{Component, ErrorPage, HeadCode, JsHook, Layout, Media, Page}
  alias MishkaCmsCore.Runtime.{Redirect, Site, Stylesheet}
  alias MishkaGervaz.Helpers
  alias MishkaGervaz.Question
  alias MishkaGervaz.Resource.Info.Table

  # Each table, with what its box calls a record and the field its row names it by.
  @tables [
    {Page, "page", :title},
    {Layout, "layout", :name},
    {ErrorPage, "error page", :name},
    {Component, "component", :name},
    {HeadCode, "head code entry", :name},
    {JsHook, "JS hook", :name},
    {Redirect, "redirect", :from_path},
    {Site, "site", :name},
    {Stylesheet, "stylesheet", :name},
    {Media, "file", :name}
  ]
  @types [:destroy, :unarchive, :permanent_destroy]

  # What each box of a row of `resource` asks about a record named `name`.
  defp asked(resource, field, name) do
    record = struct(resource, %{field => name})

    for %{type: type, confirm: confirm} <- Table.row_actions(resource),
        type in @types and not is_nil(confirm),
        do: confirm |> Helpers.resolve_confirm(record) |> unmarked()
  end

  # What each bulk box of `resource` asks about `count` rows, `nil` when the table cannot tell.
  defp asked_of_many(resource, count) do
    for %{confirm: confirm} <- Table.bulk_actions(resource), not is_nil(confirm) do
      confirm |> Question.build(count, count: count) |> Map.fetch!(:title) |> unmarked()
    end
  end

  test "a row's box names the record as its row does, quotes and markup as they were typed" do
    for {resource, kind, field} <- @tables,
        name <- [~s(Our story), ~s(The "best" <b>50%</b> {$name} %{name} {{off}})] do
      boxes = asked(resource, field, name)
      assert "Archive the #{kind} “#{name}”?" in boxes, inspect(resource)

      assert "Permanently delete the #{kind} “#{name}”? This cannot be undone." in boxes,
             inspect(resource)

      for box <- boxes, do: assert(box =~ "“#{name}”")
    end
  end

  test "a long name is cut, and one of many lines stands on one" do
    long = String.duplicate("a", 200)

    for {resource, _kind, field} <- @tables do
      for box <- asked(resource, field, long),
          do: assert(box =~ "“#{String.duplicate("a", 59)}…”")

      for box <- asked(resource, field, "One\n  two"), do: assert(box =~ "“One two”")
    end
  end

  test "a bulk box says how many are picked, and asks for all when the table cannot tell" do
    for {resource, _kind, _field} <- @tables, resource != HeadCode do
      assert [_archive, _restore, _delete | _more] = many = asked_of_many(resource, 12)
      for box <- many, do: assert(box =~ " 12 selected ", inspect({resource, box}))
      for box <- asked_of_many(resource, 1), do: assert(box =~ " the selected ", box)

      for box <- asked_of_many(resource, nil),
          do: assert(box =~ ~r/^[A-Z][a-z ]+ selected [A-Za-z ]+\?$/, box)
    end
  end
end
