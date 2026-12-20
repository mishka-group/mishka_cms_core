# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.KnowledgePages do
  @moduledoc """
  The site's own pages as a linked source of Mishka Automation's Knowledge, on the
  `knowledge:sources` event: a site admin picks "Site pages" as the way a memory keeps its pages,
  and a search of that memory finds the pages where they are, with no copy kept as a note. The
  source is declared as plain data, so the core does not depend on Automation; when it is not
  installed the event has no listener and nothing happens.

  What a reader finds is what a visitor of the site reads:

    * the pages are indexed through `MishkaCmsCore.Runtime.Page :public_list` read by the system,
      so a page that is not live (switched off, archived), or a pattern page that draws another
      record's rows (`/blog/:slug`), is never indexed, and a page that leaves that read leaves
      search; a draft is a `MishkaCmsCore.Runtime.PageDraft` and never in it;
    * each candidate is read again through `:public_list` as the reader before it is answered, on
      the reader's own site, so a locked page reaches only a reader its lock opens for
      (`MishkaCmsCore.Runtime.Resources.Preparations.OpenToVisitor`), and another site's page none;
    * `reach: {:locks, :permissions}` tags a page with its lock, so a reader who may not open it
      is filtered out before ranking.

  The text is the page's description and the words its template shows
  (`MishkaCmsCore.Runtime.Resources.Calculations.PageText`); a citation opens the page at its
  public address (`url/2`).
  """
  use MishkaInstaller.Event.Hook, event: "knowledge:sources", initial: %{priority: 50}

  alias MishkaCmsCore.Runtime.{Page, PageEditions}

  @impl true
  def call(%{maps: maps} = data) when is_list(maps),
    do: {:reply, %{data | maps: maps ++ [source()]}}

  def call(data), do: {:reply, data}

  @doc "The linked source the core declares."
  @spec source() :: map()
  def source do
    %{
      key: "cms.pages",
      label: "Site pages",
      summary: "The live pages of the site, searched where they are.",
      mode: :linked,
      resource: Page,
      read: :public_list,
      title: :title,
      text: [:description, :plain_text],
      format: :text,
      url: {__MODULE__, :url, []},
      reach: {:locks, :permissions}
    }
  end

  @doc """
  The public address of `page` on `site_id`, the first of those it answers at
  (`PageEditions.urls/2`: one per language for a page whose only capture is the language); `nil`
  when it has none.
  """
  @spec url(map(), String.t()) :: String.t() | nil
  def url(page, site_id), do: page |> PageEditions.urls(site_id) |> List.first()
end
