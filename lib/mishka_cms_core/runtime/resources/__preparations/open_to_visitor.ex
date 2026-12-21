# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Preparations.OpenToVisitor do
  @moduledoc """
  Keeps a visitor's read of the site's pages (`MishkaCmsCore.Runtime.Page :public_list`) to the
  pages its reader opens at an address of their own, by the rules the site serves a page by.

    * **An address of its own**: a literal page (`/about`), or one whose only capture is the
      language (`/:lang/about`, `MishkaCmsCore.Runtime.PageEditions.language_only?/1`). A pattern
      page such as `/blog/:slug` draws another record's rows, which its own extension answers, and
      is left out.
    * **Its lock**: a page that names no permission opens for anyone; any other only for a reader
      holding one of them (`AccessPermissions.match?/3`), as the page's own mount asks, and never
      for a visitor who is not signed in. That visitor's pages are kept in the query itself, so
      nothing they may not open is read for them.

  THE READER is the read's actor, `nil` for a visitor who is not signed in. A read made with
  `authorize?: false` is the system's and keeps every live page with an address of its own,
  locked or not, so a caller that indexes for many readers sees them all and reads again as each
  reader.

  The address and a signed-in reader's lock are asked of each row after the read, by the same
  functions the site serves a page with, so the read is not paginated.
  """
  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.{Languages, PageEditions}

  @impl true
  def prepare(query, _opts, context) do
    query
    |> Ash.Query.ensure_selected([:path, :permissions])
    |> locked_out(reader(context))
    |> Ash.Query.after_action(fn query, pages ->
      {:ok, Enum.filter(pages, &(own_address?(&1, query.tenant) and opens?(&1, reader(context))))}
    end)
  end

  @doc """
  Whether `page` answers at an address of its own on `site_id`: a literal path, or one whose only
  capture is the language.
  """
  @spec own_address?(map(), String.t() | nil) :: boolean()
  def own_address?(%{path: path}, site_id) when is_binary(path),
    do: PageEditions.language_only?(path) or is_binary(Languages.url(path, %{}, site_id))

  def own_address?(_page, _site_id), do: false

  defp reader(%{authorize?: false}), do: :system
  defp reader(context), do: {:reader, Map.get(context, :actor)}

  defp locked_out(query, {:reader, nil}),
    do: Ash.Query.filter(query, is_nil(permissions) or permissions == [])

  defp locked_out(query, _reader), do: query

  defp opens?(_page, :system), do: true
  defp opens?(%{permissions: required}, _reader) when required in [nil, []], do: true

  defp opens?(%{permissions: required}, {:reader, actor}),
    do: AccessPermissions.match?(actor, %{}, permissions: required)
end
