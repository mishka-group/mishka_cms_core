# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.DoctorChecks do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.DoctorCheck`'s actions: the extension's checks collected,
  run and repaired through `MishkaCmsCore.Install.DoctorChecks`, as the window does, and answered
  as plain data (see the resource's "Answers").
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Install.{DoctorChecks, Extensions}

  @no_extension dgettext_noop("errors", "is not an extension there is to install")
  @no_answer dgettext_noop("errors", "did not answer in time: try again in a moment")
  @no_check dgettext_noop("errors", "is not a check of this window you may run")
  @no_problem dgettext_noop(
                "errors",
                "is not a problem this check found with a repair of its own"
              )

  @impl true
  def run(%{arguments: arguments}, opts, context) do
    site_id = context.tenant || Map.get(arguments, :site_id)

    with {:ok, app} <- extension(arguments.app),
         {:ok, checks} <- collected(app, site_id, context.actor) do
      opts
      |> Keyword.fetch!(:step)
      |> step(checks, site_id, context.actor, arguments)
    end
  end

  defp extension(name) do
    case Enum.find(Extensions.installable(), &(to_string(&1.app) == name)) do
      %{app: app} -> {:ok, app}
      nil -> {:error, refusal(:app, name, @no_extension)}
    end
  end

  defp collected(app, site_id, actor) do
    case DoctorChecks.collect(app, site_id, actor) do
      {:ok, checks} -> {:ok, checks}
      {:error, :timeout} -> {:error, refusal(:app, to_string(app), @no_answer)}
    end
  end

  defp step(:checks, checks, site_id, actor, %{app: app}) do
    answer = %{
      site_id: site_id,
      app: app,
      checks: checks |> DoctorChecks.run(site_id, actor) |> Enum.map(&shown/1)
    }

    {:ok, answer}
  end

  defp step(:repair, checks, site_id, actor, %{key: key} = arguments) do
    with {:ok, check} <- found(checks, key),
         {:ok, problem} <- problem(check, site_id, actor, Map.get(arguments, :problem_id)) do
      check
      |> DoctorChecks.repair(site_id, actor, problem)
      |> repaired(key)
    end
  end

  defp found(checks, key) do
    case Enum.find(checks, &(&1.key == key and is_map(&1.repair))) do
      nil -> {:error, refusal(:key, key, @no_check)}
      check -> {:ok, check}
    end
  end

  defp problem(_check, _site_id, _actor, nil), do: {:ok, nil}

  defp problem(check, site_id, actor, id) do
    with {:problems, problems} <- DoctorChecks.run_one(check, site_id, actor),
         %{} = problem <- Enum.find(problems, &(&1.id == id and is_binary(&1.repair))) do
      {:ok, problem}
    else
      _none -> {:error, refusal(:problem_id, id, @no_problem)}
    end
  end

  defp repaired({:error, sentence}, key), do: {:error, refusal(:key, key, sentence)}

  defp repaired({status, sentence}, key) do
    answer = %{key: key, status: status, message: sentence}
    {:ok, answer}
  end

  defp shown(%{check: check, outcome: outcome}) do
    %{
      key: check.key,
      label: check.label,
      group: check.group,
      outcome: outcome_name(outcome),
      problems: problems(outcome),
      repair: check.repair && check.repair.label
    }
  end

  defp outcome_name(:ok), do: :ok
  defp outcome_name({:problems, _problems}), do: :problems
  defp outcome_name({:error, reason}), do: reason

  defp problems({:problems, problems}),
    do: Enum.map(problems, &Map.take(&1, [:id, :text, :repair]))

  defp problems(_outcome), do: []

  defp refusal(field, value, message),
    do: InvalidArgument.exception(field: field, value: value, message: message)
end
