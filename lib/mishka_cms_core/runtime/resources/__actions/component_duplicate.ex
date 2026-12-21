# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.ComponentDuplicate do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Component`'s `:duplicate` and `:master_duplicate`, the
  inspector's Duplicate as an action the modal and an agent both run: the source is read as the
  actor, its own site's row for a site user (`:read` on the call's tenant), any row for a master
  (`:master_get`), and copied by `MishkaCmsCore.Runtime.ComponentCopy.duplicate/3`, which writes
  the copy through the resource's own create as the actor.

  Answers the copy. A shared row a site user can read but not copy is an
  `Ash.Error.Changes.InvalidArgument` on `component_id`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.{Component, ComponentCopy}

  @not_here dgettext_noop("errors", "is shared by every site, so only a master copies it")

  @impl true
  def run(%{arguments: %{component_id: id}}, opts, context) do
    with {:ok, source} <- source(Keyword.get(opts, :master?, false), id, context) do
      source
      |> ComponentCopy.duplicate(context.actor)
      |> copied(id)
    end
  end

  defp source(true, id, context),
    do: Ash.get(Component, id, action: :master_get, actor: context.actor)

  defp source(false, id, context),
    do: Ash.get(Component, id, action: :read, actor: context.actor, tenant: context.tenant)

  defp copied({:error, :out_of_scope}, id),
    do: {:error, InvalidArgument.exception(field: :component_id, value: id, message: @not_here)}

  defp copied(result, _id), do: result
end
