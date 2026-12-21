# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.ShareCardRegenerate do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Page`'s `:regenerate_share_card` and its master twin, a page
  form's share card Regenerate as an action the form and an agent both run: the page is read as the
  actor on the site (the call's tenant, or a master's `site_id`), so a page the actor may not read
  is not found, and its card is drawn again over the old file in the background
  (`MishkaCmsCore.Runtime.ShareCard.refresh/3` with `force: true`).

  Answers `%{site_id: id, page_id: id}`.
  """
  use Ash.Resource.Actions.Implementation

  alias MishkaCmsCore.Runtime.{Page, ShareCard}

  @impl true
  def run(%{arguments: %{page_id: page_id} = arguments}, _opts, context) do
    site_id = context.tenant || Map.get(arguments, :site_id)

    with {:ok, page} <-
           Ash.get(Page, page_id, action: :read, actor: context.actor, tenant: site_id),
         :ok <- ShareCard.refresh(site_id, {:page, page.id}, force: true) do
      answer = %{site_id: site_id, page_id: page.id}
      {:ok, answer}
    end
  end
end
