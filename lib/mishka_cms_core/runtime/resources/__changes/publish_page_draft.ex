# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.PublishPageDraft do
  @moduledoc """
  After a `:publish` / `:master_publish` of a `MishkaCmsCore.Runtime.PageDraft`, writes the
  draft's fields to the live `MishkaCmsCore.Runtime.Page` — creating the page when the draft has
  no `source_page_id`, otherwise updating the existing page.

  The write is scoped to the draft's site (`tenant: draft.site_id`, `authorize?: false`), so it
  behaves identically for master and tenant publishes and triggers the normal Page compile
  pipeline (`Changes.SendToOban`). It runs in an `after_action`, so a Page write failure (e.g. a
  duplicate path for a brand-new draft) rolls the whole publish transaction back and surfaces the
  error.

  An existing page keeps its own code — `MishkaCmsCore.Runtime.Authoring.CodeAccess.fields/0`. The
  builder's code drawer writes it to the page directly, so a draft only holds the copy it forked.
  A new page takes the draft's code with the trust each entry holds on the draft, named as the
  write's `code_source` (`MishkaCmsCore.Runtime.Resources.Changes.SignCode.copying/1`): signed
  code stays signed, and code planted on the draft stays unsigned and inert.

  The draft's `element_css` then goes into the page's element-CSS row, written as the publishing
  actor, in the same transaction (`MishkaCmsCore.Runtime.Authoring.Drafts.publish_element_css/3`).
  The layout and error-page publishes do the same.
  """
  use Ash.Resource.Change

  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCore.Runtime.Authoring.CodeAccess
  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Resources.Changes.SignCode

  # A PUBLISH COPIES WHAT THE DRAFT HOLDS, templates included, and checks no code: the check ran
  # when a person wrote the draft. See `MishkaCmsCore.Runtime.Resources.Validations.CodeChange`.
  @publish %{page_code: :publish}

  @page_fields [
    :name,
    :title,
    :path,
    :section,
    :template,
    :description,
    :format,
    :priority,
    :extra,
    :content,
    :seo_tags,
    :schema,
    :events,
    :infos,
    :state,
    :resource_links,
    :helpers,
    :active,
    :precompile,
    :permissions,
    :layout_id,
    :language,
    :language_group_id
  ]

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, draft ->
      with {:ok, page} <- apply_to_live(draft),
           {:ok, _rules} <- Drafts.publish_element_css(draft, page, context.actor) do
        {:ok, draft}
      end
    end)
  end

  defp apply_to_live(%{source_page_id: nil} = draft) do
    Page
    |> Ash.Changeset.for_create(:create, page_attrs(draft),
      tenant: draft.site_id,
      authorize?: false,
      context: Map.merge(@publish, SignCode.copying(draft))
    )
    |> Ash.create()
  end

  # THE PAGE'S CODE IS NOT THE DRAFT'S TO WRITE. The code drawer saves it to the live page, and a
  # draft holds only the copy it forked when it was taken — so writing that back would delete code
  # saved since. A new page has no code but the draft's, so the create above keeps it.
  defp apply_to_live(%{source_page_id: page_id} = draft) do
    case Ash.get(Page, page_id, tenant: draft.site_id, authorize?: false) do
      {:ok, page} ->
        page
        |> Ash.Changeset.for_update(:update, carried(draft),
          tenant: draft.site_id,
          authorize?: false,
          context: @publish
        )
        |> Ash.update()

      {:error, _} = error ->
        error
    end
  end

  @doc """
  What publishing `draft` writes over the page it was made from: every field it carries but the
  page's code (`MishkaCmsCore.Runtime.Authoring.CodeAccess.fields/0`).

  The editor publishes its working copy straight to the page, and asks
  `MishkaCmsCore.Runtime.Authoring.Drafts.carried/2` for this, so both publishes write the same.
  """
  @spec carried(struct()) :: map()
  def carried(draft), do: draft |> page_attrs() |> Map.drop(CodeAccess.fields())

  # A DRAFT THAT NAMES NO LANGUAGE GROUP SAYS NOTHING ABOUT ONE. Handing the page `nil` would make a
  # translation the master of a group of its own — `SetLanguageGroupId` turns an emptied group into
  # the page's own id — so the key is left out, and a new page starts its group the way any create
  # does.
  defp page_attrs(draft) do
    draft
    |> Map.take(@page_fields)
    |> Map.reject(fn {key, value} -> key == :language_group_id and is_nil(value) end)
  end
end
