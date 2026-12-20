# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Calculations.PageText do
  @moduledoc """
  The words a template shows a reader as plain text, one line per run of text, for a search that
  reads a page as text (`MishkaCmsCore.Runtime.Page :plain_text`).

  The template is read by the editor's own parser (`MishkaCmsCore.Runtime.Authoring.Tree`), so
  only its text nodes are kept, in document order, each with its tags taken out and its entities
  read (`MishkaCmsCore.PlainText.from_html/1`). An expression (`{@title}`, `<%= ... %>`), a
  comment and what a `<script>`, `<style>` or `<template>` holds are not text a reader sees, and
  are left out. A template the parser refuses has no text (`nil`).

      calculate :plain_text, :string, MishkaCmsCore.Runtime.Resources.Calculations.PageText
  """
  use Ash.Resource.Calculation

  alias MishkaCmsCore.PlainText
  alias MishkaCmsCore.Runtime.Authoring.Tree

  @unread ~w(script style template)

  @impl true
  def load(_query, _opts, _context), do: [:template]

  @impl true
  def calculate(records, _opts, _context), do: Enum.map(records, &text(&1.template))

  @doc "The text `template` shows, one line per run of text; `nil` when it does not parse."
  @spec text(String.t() | nil) :: String.t() | nil
  def text(template) do
    case Tree.parse(template) do
      {:ok, tree} ->
        tree
        |> Tree.children(:root)
        |> Enum.flat_map(&words(tree, &1))
        |> Enum.join("\n")

      {:error, _reason} ->
        nil
    end
  end

  defp words(_tree, %{kind: :text, text: text}) when is_binary(text) do
    case text |> PlainText.from_html() |> String.trim() do
      "" -> []
      words -> [words]
    end
  end

  defp words(_tree, %{kind: :tag, tag: tag}) when tag in @unread, do: []

  defp words(tree, %{kind: kind, id: id}) when kind in [:tag, :component, :slot],
    do: tree |> Tree.children(id) |> Enum.flat_map(&words(tree, &1))

  defp words(_tree, _node), do: []
end
