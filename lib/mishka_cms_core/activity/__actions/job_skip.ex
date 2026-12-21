# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.Actions.JobSkip do
  @moduledoc """
  The body of `MishkaCmsCore.Activity.ActivityEntry`'s `:skip_job` and `:bring_back_job`: the
  activity log's Skip and Bring back, through `MishkaCmsCore.Activity.Sources.Oban.skip/3` and
  `bring_back/2`, so the page and an agent run the same code under the same rules (the activity
  log's permission, and only a job of a site the actor reaches).

  Answers `%{job_id: id, state: state, skipped: boolean}`, the job as it is now. A job the actor may
  not change is an `Ash.Error.Forbidden.Policy`; one that is gone, not failed (for a skip) or not
  skipped (for a bring back) an `Ash.Error.Changes.InvalidArgument` on `job_id` with one sentence.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Activity.Sources.Oban, as: ObanSource

  @refusals %{
    not_found: dgettext_noop("errors", "This job is no longer there."),
    not_failed: dgettext_noop("errors", "Only a failed job can be skipped."),
    not_skipped: dgettext_noop("errors", "This job is not skipped.")
  }

  @impl true
  def run(%{arguments: arguments} = input, opts, context) do
    opts
    |> Keyword.fetch!(:step)
    |> step(context.actor, arguments)
    |> answered(input, arguments.job_id)
  end

  defp step(:skip, actor, %{job_id: id} = arguments),
    do: ObanSource.skip(actor, id, Map.get(arguments, :reason))

  defp step(:bring_back, actor, %{job_id: id}), do: ObanSource.bring_back(actor, id)

  defp answered({:ok, job}, _input, _id) do
    answer = %{job_id: job.id, state: job.state, skipped: MishkaCmsCore.Skip.skipped_job?(job)}
    {:ok, answer}
  end

  defp answered({:error, :forbidden}, input, _id),
    do:
      {:error,
       Ash.Error.Forbidden.Policy.exception(resource: input.resource, action: input.action.name)}

  defp answered({:error, reason}, _input, id),
    do: {:error, InvalidArgument.exception(field: :job_id, value: id, message: @refusals[reason])}
end
