# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.PublishErrorPageDraft do
  @moduledoc """
  After a `:publish` / `:master_publish` of a `MishkaCmsCore.Runtime.ErrorPageDraft`, writes the
  draft's fields (including the whole `error_pages` collection) to the live
  `MishkaCmsCore.Runtime.ErrorPage` — creating it when the draft has no `source_error_page_id`,
  otherwise updating it.

  Scoped to the draft's site (`tenant: draft.site_id`, `authorize?: false`), in an `after_action`, so
  a write failure rolls the whole publish transaction back. A new error page takes the draft's
  helpers with the trust each holds on the draft, as a new page takes its code. The ErrorPage
  analogue of `MishkaCmsCore.Runtime.Resources.Changes.PublishPageDraft`.
  """
  use Ash.Resource.Change

  alias MishkaCmsCore.Runtime.ErrorPage
  alias MishkaCmsCore.Runtime.Authoring.CodeAccess
  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Resources.Changes.SignCode

  # A PUBLISH COPIES WHAT THE DRAFT HOLDS, templates included, and checks no code: the check ran
  # when a person wrote the draft. See `MishkaCmsCore.Runtime.Resources.Validations.CodeChange`.
  @publish %{page_code: :publish}

  @error_page_fields [
    :name,
    :path,
    :root_layout_template,
    :format,
    :priority,
    :error_pages,
    :helpers,
    :active,
    :precompile,
    :extra
  ]

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, draft ->
      with {:ok, error_page} <- apply_to_live(draft),
           {:ok, _rules} <- Drafts.publish_element_css(draft, error_page, context.actor) do
        {:ok, draft}
      end
    end)
  end

  defp apply_to_live(%{source_error_page_id: nil} = draft) do
    ErrorPage
    |> Ash.Changeset.for_create(:create, error_page_attrs(draft),
      tenant: draft.site_id,
      authorize?: false,
      context: Map.merge(@publish, SignCode.copying(draft))
    )
    |> Ash.create()
  end

  # THE ERROR PAGE'S `helpers` ARE NOT THE DRAFT'S TO WRITE — the code drawer saves them to the live
  # error page and the draft holds only the copy it forked. See `Changes.PublishPageDraft`.
  defp apply_to_live(%{source_error_page_id: error_page_id} = draft) do
    case Ash.get(ErrorPage, error_page_id, tenant: draft.site_id, authorize?: false) do
      {:ok, error_page} ->
        error_page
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
  What publishing `draft` writes over the error page it was made from: every field it carries but
  the error page's code. See `MishkaCmsCore.Runtime.Resources.Changes.PublishPageDraft.carried/1`.
  """
  @spec carried(struct()) :: map()
  def carried(draft), do: draft |> error_page_attrs() |> Map.drop(CodeAccess.fields())

  defp error_page_attrs(draft), do: Map.take(draft, @error_page_fields)
end
