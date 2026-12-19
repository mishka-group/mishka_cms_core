# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.JobSkipActionsTest do
  @moduledoc """
  `MishkaCmsCore.Activity.ActivityEntry`'s `:skip_job` and `:bring_back_job`, the activity log's
  Skip and Bring back as actions the page and an agent both run: a site admin skips and brings back
  a failed job of their own site and is refused another site's, a master reaches every site's, a
  user without the activity log is refused, and an agent is served both, the skip asked first. The
  log's totals (`:counts`) are an action too.
  """
  use MishkaCmsCore.DataCase, async: false

  import Ecto.Query

  alias MishkaCmsCore.Activity.ActivityEntry
  alias MishkaCmsCore.Agent.{Actions, CoreActions}

  defmodule ReportMailer do
    @moduledoc false
    use Oban.Worker, queue: :default

    @impl Oban.Worker
    def perform(_job), do: :ok
  end

  setup do
    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      admin:
        create_user_with_permissions!(["admin:dashboard:runtime:activity"], site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:runtime:activity"]),
      nobody: create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id)
    }
  end

  defp run(action, arguments, actor) do
    ActivityEntry
    |> Ash.ActionInput.for_action(action, arguments, actor: actor)
    |> Ash.run_action()
  end

  defp job!(site_id) do
    job =
      MishkaCmsCore.Repo.insert!(
        Oban.Job.new(%{"site_id" => site_id}, worker: ReportMailer, queue: "default")
      )

    now = DateTime.utc_now()

    MishkaCmsCore.Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
      set: [state: "discarded", discarded_at: now, attempted_at: now, attempt: 1]
    )

    job
  end

  test "a site admin skips their own site's failed job with a reason, and brings it back", ctx do
    job = job!(ctx.site.id)

    assert {:ok, %{skipped: true, job_id: id}} =
             run(:skip_job, %{job_id: job.id, reason: "paid by bank"}, ctx.admin)

    assert id == job.id
    reloaded = MishkaCmsCore.Repo.get!(Oban.Job, job.id)
    assert reloaded.meta["skipped"]["reason"] == "paid by bank"

    assert {:error, %Ash.Error.Invalid{}} = run(:skip_job, %{job_id: job.id}, ctx.admin)

    assert {:ok, %{skipped: false, state: "discarded"}} =
             run(:bring_back_job, %{job_id: job.id}, ctx.admin)

    assert {:error, %Ash.Error.Invalid{}} = run(:bring_back_job, %{job_id: job.id}, ctx.admin)
  end

  test "a site admin is refused another site's job, and a user without the log every job", ctx do
    job = job!(ctx.other.id)

    assert {:error, %Ash.Error.Invalid{}} = run(:skip_job, %{job_id: job.id}, ctx.admin)
    assert {:error, %Ash.Error.Forbidden{}} = run(:skip_job, %{job_id: job.id}, ctx.nobody)
    refute MishkaCmsCore.Repo.get!(Oban.Job, job.id).meta["skipped"]
  end

  test "a master skips and brings back a job of any site", ctx do
    job = job!(ctx.other.id)

    assert {:ok, %{skipped: true}} = run(:skip_job, %{job_id: job.id}, ctx.master)
    assert {:ok, %{skipped: false}} = run(:bring_back_job, %{job_id: job.id}, ctx.master)
  end

  test "the log's totals answer what the log's headline shows each viewer", ctx do
    assert {:ok, totals} = run(:counts, %{}, ctx.admin)
    assert totals == ActivityEntry.counts(ctx.admin)
    assert {:ok, every} = run(:counts, %{}, ctx.master)
    assert every == ActivityEntry.counts(ctx.master)
    assert {:error, %Ash.Error.Forbidden{}} = run(:counts, %{}, ctx.nobody)
  end

  test "an agent is served both, to site users too, and asked first only for a skip" do
    maps = Map.new(Actions.actions(CoreActions), &{&1.name, &1})

    assert %{open_to: :staff, rule: :ask} = maps["activity:activity_entry:skip_job"]
    assert %{open_to: :staff, rule: nil} = maps["activity:activity_entry:bring_back_job"]
    assert %{open_to: :staff} = maps["activity:activity_entry:read"]
    assert %{open_to: :staff, type: :read} = maps["activity:activity_entry:counts"]
  end
end
