# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.SiteHealthActionsTest do
  @moduledoc """
  `MishkaCmsCore.Runtime.Site`'s health actions, the Sites page's expanded row as actions the page
  and an agent both run: a site admin reads their own site's card and retries, cancels or deletes
  its failed compile jobs, and is refused another site's; a master reaches every site; a job the
  card does not list is refused; and the agent is served them, asked first for the deletes.
  """
  use MishkaCmsCore.DataCase, async: false
  import Ecto.Query

  alias MishkaCmsCore.Agent.{Actions, CoreActions}
  alias MishkaCmsCore.Runtime.Site
  alias MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker

  setup do
    site = create_site!(active: true)
    other = create_site!(active: true)

    %{
      site: site,
      other: other,
      admin: create_user_with_permissions!(["admin:dashboard:runtime:site"], site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:runtime:site"]),
      nobody: create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  defp job!(site, state) do
    {:ok, job} =
      %{
        "site_id" => site.id,
        "resource" => "MishkaCmsCore.Runtime.Page",
        "action" => "update",
        "data" => %{"id" => Ecto.UUID.generate(), "site_id" => site.id, "name" => "about"}
      }
      |> RuntimeCompilerWorker.new(queue: :modules)
      |> Oban.insert()

    now = DateTime.utc_now()

    {1, _} =
      Oban.Repo.update_all(
        Oban.config(),
        from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: state, attempted_at: now, discarded_at: now]
      )

    job
  end

  defp run(action, arguments, actor) do
    Site
    |> Ash.ActionInput.for_action(action, arguments, actor: actor)
    |> Ash.run_action()
  end

  defp state(job), do: MishkaCmsCore.Repo.get(Oban.Job, job.id) |> then(&(&1 && &1.state))

  test "a site admin reads their own site's card and is refused another site's", ctx do
    job = job!(ctx.site, "discarded")

    assert {:ok, health} = run(:health, %{site_id: ctx.site.id}, ctx.admin)
    assert [%{id: id}] = health.unrecovered
    assert id == to_string(job.id)
    refute Map.has_key?(health, :recent)

    assert {:error, _not_theirs} = run(:health, %{site_id: ctx.other.id}, ctx.admin)
    assert {:error, %Ash.Error.Forbidden{}} = run(:health, %{site_id: ctx.site.id}, ctx.nobody)
  end

  test "a site admin cancels and deletes their own site's failed job, never another site's",
       ctx do
    job = job!(ctx.site, "retryable")
    foreign = job!(ctx.other, "discarded")

    assert {:ok, %{job_id: _}} =
             run(:cancel_job, %{site_id: ctx.site.id, job_id: job.id}, ctx.admin)

    assert state(job) == "cancelled"

    assert {:error, %Ash.Error.Invalid{}} =
             run(:delete_job, %{site_id: ctx.site.id, job_id: foreign.id}, ctx.admin)

    assert {:error, _not_theirs} =
             run(:delete_job, %{site_id: ctx.other.id, job_id: foreign.id}, ctx.admin)

    assert state(foreign) == "discarded"

    assert {:ok, _deleted} = run(:delete_job, %{site_id: ctx.site.id, job_id: job.id}, ctx.admin)
    assert state(job) == nil
  end

  test "a master retries a job of any site and clears another site's failures", ctx do
    retried = job!(ctx.other, "discarded")

    assert {:ok, _retried} =
             run(:retry_job, %{site_id: ctx.other.id, job_id: retried.id}, ctx.master)

    assert state(retried) == "available"

    failed = job!(ctx.other, "discarded")

    assert {:ok, %{deleted: deleted}} =
             run(:dismiss_failures, %{site_id: ctx.other.id}, ctx.master)

    assert failed.id in deleted
    assert state(failed) == nil
  end

  test "the agent is served the card to site users too, and asked first for the deletes" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{type: :read, open_to: :staff} = maps["runtime:site:health"]
    assert %{open_to: :staff, rule: nil} = maps["runtime:site:retry_job"]
    assert %{open_to: :staff, rule: nil} = maps["runtime:site:cancel_job"]
    assert %{open_to: :staff, rule: :ask} = maps["runtime:site:delete_job"]
    assert %{open_to: :staff, rule: :ask} = maps["runtime:site:dismiss_failures"]
  end
end
