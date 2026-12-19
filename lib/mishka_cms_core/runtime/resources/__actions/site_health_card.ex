# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.SiteHealthCard do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.Site`'s health actions, the Sites page's expanded row as Ash
  actions, so the page and an agent run the same code: read the site's health card
  (`MishkaCmsCore.Runtime.SiteHealth.compute/1`), and retry, cancel or delete one of its failed
  compile jobs, or clear them all.

  The site is read as the actor (`:master_get` for a master, `:tenant_get` on their own site for a
  site user), so whoever may not open the site gets nothing. A job is touched only when it is one
  of the site's failed compile jobs the card lists: retry and cancel take one whose target is still
  failed, delete and the clear take a recovered one too. Any other job is refused on `job_id`.

  ## Answers

    * `:health` — the card's map, less its recent activity, which the activity log's read answers.
    * `:retry_job`, `:cancel_job`, `:delete_job` — `%{site_id: id, job_id: id}`.
    * `:dismiss_failures` — `%{site_id: id, deleted: [job_id]}`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Runtime.{Site, SiteHealth}

  @not_listed dgettext_noop("errors", "is not a failed compile job of this site")

  @impl true
  def run(%{arguments: arguments}, opts, context) do
    with {:ok, site} <- site(arguments.site_id, context.actor) do
      opts |> Keyword.fetch!(:step) |> step(site, arguments)
    end
  end

  defp site(id, %{site_id: site_id} = actor) when is_binary(site_id),
    do: Ash.get(Site, id, action: :tenant_get, actor: actor, tenant: site_id)

  defp site(id, actor), do: Ash.get(Site, id, action: :master_get, actor: actor)

  defp step(:health, site, _arguments) do
    health = site |> SiteHealth.compute() |> Map.delete(:recent)
    {:ok, health}
  end

  defp step(:dismiss_failures, site, _arguments) do
    %{unrecovered: unrecovered, recovered: recovered} = SiteHealth.failed_jobs(site)
    deleted = Enum.map(unrecovered ++ recovered, &String.to_integer/1)
    Enum.each(deleted, &Oban.delete_job/1)

    answer = %{site_id: site.id, deleted: deleted}
    {:ok, answer}
  end

  defp step(step, site, %{job_id: job_id}) do
    site
    |> SiteHealth.failed_jobs()
    |> listed(step)
    |> Enum.member?(to_string(job_id))
    |> touched(step, site, job_id)
  end

  defp listed(%{unrecovered: unrecovered}, step) when step in [:retry_job, :cancel_job],
    do: unrecovered

  defp listed(%{unrecovered: unrecovered, recovered: recovered}, :delete_job),
    do: unrecovered ++ recovered

  defp touched(false, _step, _site, job_id),
    do: {:error, InvalidArgument.exception(field: :job_id, value: job_id, message: @not_listed)}

  defp touched(true, step, site, job_id) do
    job(step, job_id)

    answer = %{site_id: site.id, job_id: job_id}
    {:ok, answer}
  end

  defp job(:retry_job, id), do: Oban.retry_job(id)
  defp job(:cancel_job, id), do: Oban.cancel_job(id)
  defp job(:delete_job, id), do: Oban.delete_job(id)
end
