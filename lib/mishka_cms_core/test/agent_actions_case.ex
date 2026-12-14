# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.AgentActionsCase do
  @moduledoc """
  The contract of a plugin on `"agent:actions"` (`MishkaCmsCore.Agent.Actions`) as one `use` line
  in its extension's suite:

      defmodule MyExtension.Plugins.AgentActionsTest do
        use MishkaCmsCore.Test.AgentActionsCase, plugin: MyExtension.Plugins.AgentActions
      end

  It reads the plugin's domains again from `Ash.Resource.Info` and proves that:

    * every action of every resource of the domains is served or skipped with a reason, so an
      action added to a resource is never out of an agent's reach without a word;
    * every served map names an action its resource has, and so does its master twin;
    * no name is served twice;
    * every action has a summary of its own, true for whoever may run it. The actions whose summary
      was written for them, with no `description` on the action or its twin, the site user's actions
      whose summary is only their master twin's, and the site user's actions whose own summary
      speaks of a master ("or filtered by site_id for master users"), are printed; with
      `summaries: :required` the test fails instead, for an extension whose actions are all
      described.

  The plugin need not run: the tests read its declaration and its kept maps, ask no event and run
  no query, so they are `async: true` and take milliseconds.

  The same checks are functions for a test of your own, each failing with the list of what is
  wrong: `covered!/1`, `real!/1`, `once!/1` and `described!/2`.
  """

  use ExUnit.CaseTemplate

  using opts do
    quote do
      use ExUnit.Case, async: true

      @agent_actions_plugin Keyword.fetch!(unquote(opts), :plugin)
      @agent_actions_summaries Keyword.get(unquote(opts), :summaries, :listed)

      test "every action of the domains is declared or skipped with a reason" do
        MishkaCmsCore.Test.AgentActionsCase.covered!(@agent_actions_plugin)
      end

      test "every declared map names a real action, and so does its master twin" do
        MishkaCmsCore.Test.AgentActionsCase.real!(@agent_actions_plugin)
      end

      test "every name is declared once" do
        MishkaCmsCore.Test.AgentActionsCase.once!(@agent_actions_plugin)
      end

      test "every action has a summary of its own" do
        MishkaCmsCore.Test.AgentActionsCase.described!(
          @agent_actions_plugin,
          @agent_actions_summaries
        )
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaCmsCore.Agent.Actions

  @doc "Fails when an action of the plugin's domains is neither served nor skipped."
  @spec covered!(module()) :: :ok
  def covered!(plugin) do
    plugin
    |> Actions.report()
    |> Map.fetch!(:uncovered)
    |> none!(
      "#{inspect(plugin)} neither declares nor skips these actions; add a skip with a reason, or forget the kept maps"
    )
  end

  @doc "Fails when a served map, or its master twin, names an action its resource does not have."
  @spec real!(module()) :: :ok
  def real!(plugin) do
    plugin
    |> Actions.report()
    |> Map.fetch!(:unknown)
    |> none!("#{inspect(plugin)} serves maps whose action is not on their resource")
  end

  @doc "Fails when two served maps share a name."
  @spec once!(module()) :: :ok
  def once!(plugin) do
    plugin
    |> Actions.report()
    |> Map.fetch!(:twice)
    |> none!("#{inspect(plugin)} serves these names more than once; give the plugin a prefix")
  end

  @doc """
  Lists the served maps whose summary was written for them, those whose site user's action reads
  only its master twin's description, and those a site user runs whose summary speaks of a master,
  or fails on them when `summaries` is `:required`.
  """
  @spec described!(module(), :listed | :required) :: :ok
  def described!(plugin, summaries) do
    report = Actions.report(plugin)

    [
      {report.undescribed, "have no description, so agents read a written summary"},
      {report.borrowed,
       "are a site user's with no description, so agents read the master twin's"},
      {report.for_masters,
       "are a site user's whose summary speaks of a master, which a site user is not"}
    ]
    |> Enum.reject(&match?({[], _why}, &1))
    |> undescribed(plugin, summaries)
  end

  defp undescribed([], _plugin, _summaries), do: :ok
  defp undescribed(groups, plugin, :required), do: groups |> told(plugin) |> flunk()
  defp undescribed(groups, plugin, :listed), do: IO.puts(:stderr, told(groups, plugin))

  defp told(groups, plugin) do
    Enum.map_join(groups, "\n", fn {names, why} ->
      "#{inspect(plugin)}: #{length(names)} actions #{why}:\n  " <> Enum.join(names, "\n  ")
    end)
  end

  defp none!(found, message) do
    assert found == [], "#{message}:\n  " <> Enum.map_join(found, "\n  ", &inspect/1)
    :ok
  end
end
