# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.ActionsTest do
  @moduledoc """
  An extension's Ash actions become agent maps with no hand-written list: twins pair, master-only
  and tenantless actions are a master's, a skip takes away exactly what it names and needs a reason,
  and the maps are served from the event with no query until the plugin stops.

  The event is global, so the file is not async.
  """
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Test.AgentActions.{Article, Shelf, Shop, ViewCount}
  alias MishkaCmsCore.Test.AgentActionsCase
  alias MishkaCmsCore.Test.Plugins.AgentActions, as: Plugin
  alias MishkaInstaller.Event.Event

  @skipped ~w(shop:view_count:read shop:view_count:create shop:article:engine_read shop:article_version:create)

  setup do
    on_exit(fn -> Actions.forget(Plugin) end)
  end

  defp named(maps), do: Map.new(maps, &{&1.name, &1})

  defp names(opts), do: opts |> Actions.declare!() |> Actions.derive() |> MapSet.new(& &1.name)

  describe "derive/1" do
    test "pairs a tenant action with its master twin and carries the declared rule" do
      maps = Plugin |> Actions.actions() |> named()

      assert %{
               resource: Article,
               action: :publish,
               master_action: :master_publish,
               type: :update,
               group: "content",
               open_to: :staff,
               rule: nil,
               summary: "Publishes an article",
               app: :mishka_cms_core
             } = maps["shop:article:publish"]

      assert %{
               action: :permanent_destroy,
               master_action: :master_permanent_destroy,
               rule: :person
             } =
               maps["shop:article:permanent_destroy"]

      refute Enum.any?(Map.keys(maps), &String.contains?(&1, ":master_"))
    end

    test "gives a master the actions only a master has, and those of a resource with no tenant" do
      maps = Plugin |> Actions.actions() |> named()

      assert %{action: nil, master_action: :master_purge, type: :action, open_to: :master} =
               maps["shop:article:purge"]

      assert %{resource: Shelf, action: :create, master_action: nil, open_to: :master} =
               maps["shop:shelf:create"]
    end

    test "derives the paper trail's version resource under its own name" do
      maps = Plugin |> Actions.actions() |> named()

      assert %{resource: Article.Version, action: :read, open_to: :staff} =
               maps["shop:article_version:read"]

      refute Map.has_key?(maps, "shop:article_version:create")
    end

    test "writes a summary from the type and the resource when the action has no description" do
      assert %{summary: "Reads shelf records."} =
               Plugin |> Actions.actions() |> named() |> Map.fetch!("shop:shelf:read")
    end

    test "names every map with the plugin's prefix when it gives one, and groups by it" do
      maps = [domains: [Shop], prefix: "store"] |> Actions.declare!() |> Actions.derive()

      assert maps != []
      assert Enum.all?(maps, &(String.starts_with?(&1.name, "store:") and &1.group == "store"))

      assert [domains: [Shop]]
             |> Actions.declare!()
             |> Actions.derive()
             |> Enum.all?(&(&1.group == "shop"))
    end

    test "meets the core's hand-written operations by name, twin and all" do
      maps =
        [domains: [MishkaCmsCore.Runtime]] |> Actions.declare!() |> Actions.derive() |> named()

      for %Operation{name: name, action: action, master_action: master} <-
            MishkaCmsCore.Agent.Runtime.operations() do
        assert %{action: ^action, master_action: ^master} = maps[name], name
      end
    end
  end

  describe "skip" do
    test "removes exactly the actions it names" do
      every = names(domains: [Shop])
      served = Plugin |> Actions.actions() |> MapSet.new(& &1.name)

      assert MapSet.difference(every, served) == MapSet.new(@skipped)
      assert MapSet.subset?(served, every)
    end

    test "naming either twin skips the pair, which is one tool" do
      every = names(domains: [Shop])
      left = names(domains: [Shop], skip: [{Article, [:master_publish], "published by a person"}])

      assert MapSet.difference(every, left) == MapSet.new(["shop:article:publish"])
    end

    test "is refused without a reason, or naming what the domains do not have" do
      for {skip, message} <- [
            {{ViewCount, :all}, ~r/written reason/},
            {{ViewCount, :all, "  "}, ~r/written reason/},
            {{ViewCount, [], "no actions"}, ~r/written reason/},
            {{MishkaCmsCore.Runtime.Page, :all, "not ours"}, ~r/not a resource of its domains/},
            {{Article, [:archive], "never written"}, ~r/not its actions/}
          ] do
        assert_raise ArgumentError, message, fn ->
          Actions.declare!(domains: [Shop], skip: [skip])
        end
      end
    end

    test "with no reason, the plugin does not compile" do
      plugin =
        quote do
          defmodule MishkaCmsCore.Test.Plugins.AgentActionsNoReason do
            use MishkaCmsCore.Agent.Actions,
              domains: [MishkaCmsCore.Test.AgentActions.Shop],
              skip: [{MishkaCmsCore.Test.AgentActions.ViewCount, :all}]
          end
        end

      assert_raise ArgumentError, ~r/written reason/, fn -> Code.compile_quoted(plugin) end
      refute Code.ensure_loaded?(MishkaCmsCore.Test.Plugins.AgentActionsNoReason)
    end
  end

  describe "declare!/1" do
    test "refuses a rule that is not one of three, on a skipped action, or on no action" do
      for {opts, message} <- [
            {[rules: [{Article, :publish, :sometimes}]], ~r/:ask \| :person \| :never/},
            {[rules: [{Article, :retire, :person}]], ~r/not its actions/},
            {[
               skip: [{Article, [:publish], "by a person"}],
               rules: [{Article, :master_publish, :ask}]
             ], ~r/which it skips/}
          ] do
        assert_raise ArgumentError, message, fn -> Actions.declare!([domains: [Shop]] ++ opts) end
      end
    end

    test "refuses an unknown option, no domain, and a module that is not an Ash domain" do
      assert_raise ArgumentError, ~r/skips/, fn ->
        Actions.declare!(domains: [Shop], skips: [])
      end

      assert_raise ArgumentError, ~r/invalid agent actions/, fn ->
        Actions.declare!(domains: [])
      end

      assert_raise ArgumentError, ~r/not an Ash domain/, fn ->
        Actions.declare!(domains: [Article])
      end
    end
  end

  describe "on the agent:actions event" do
    setup do
      MishkaCmsCore.Test.Installer.register!(Plugin, Actions.event())
    end

    test "all/0 serves the running plugin's maps, derived once and read with no query" do
      Actions.forget(Plugin)

      ref =
        :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :agent_actions, :derived]])

      {[first, again], queries} = queries(fn -> [Actions.all(), Actions.all()] end)

      assert first == again
      assert %{action: :publish} = Actions.lookup("shop:article:publish")
      assert Actions.lookup("shop:view_count:read") == nil
      assert queries == 0

      assert_received {[:mishka_cms, :agent_actions, :derived], ^ref, %{count: count},
                       %{plugin: Plugin}}

      own = Actions.actions(Plugin)
      assert count == length(own)
      assert Enum.all?(own, &(&1 in first))
      refute_received {[:mishka_cms, :agent_actions, :derived], ^ref, _, _}
    end

    test "stopping the plugin takes its maps away" do
      assert Actions.lookup("shop:article:publish")

      MishkaInstaller.subscribe("event")
      {:ok, _} = Event.stop(:name, Plugin, false)
      assert_receive %{channel: "event", status: :stop, data: %{name: Plugin}}
      MishkaInstaller.unsubscribe("event")

      assert Actions.lookup("shop:article:publish") == nil
      refute Enum.any?(Actions.all(), &(&1.resource in [Article, Shelf]))
    end
  end

  describe "the case template" do
    test "fails when an action is neither declared nor skipped" do
      kept = Plugin |> Actions.actions() |> Enum.reject(&(&1.name == "shop:article:publish"))
      :persistent_term.put({Actions, Plugin}, kept)

      assert %{uncovered: [{Article, :publish}, {Article, :master_publish}]} =
               Actions.report(Plugin)

      assert_raise ExUnit.AssertionError, ~r/neither declares nor skips.*:publish/s, fn ->
        AgentActionsCase.covered!(Plugin)
      end
    end

    test "fails when a map names an action its resource does not have, or a name twice" do
      [first | _] = kept = Actions.actions(Plugin)
      :persistent_term.put({Actions, Plugin}, [%{first | master_action: :master_retire} | kept])

      assert_raise ExUnit.AssertionError, ~r/master_retire/, fn ->
        AgentActionsCase.real!(Plugin)
      end

      assert_raise ExUnit.AssertionError, ~r/#{first.name}/, fn ->
        AgentActionsCase.once!(Plugin)
      end
    end

    test "fails on an undescribed action only when summaries are required" do
      assert ExUnit.CaptureIO.capture_io(:stderr, fn ->
               AgentActionsCase.described!(Plugin, :listed)
             end) =~ "shop:shelf:read"

      assert_raise ExUnit.AssertionError, ~r/shop:shelf:read/, fn ->
        AgentActionsCase.described!(Plugin, :required)
      end
    end
  end

  defp queries(fun) do
    handler = "agent-actions-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach(
      handler,
      [:mishka_cms_core, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test, do: send(test, {:query, handler})
      end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)

    {result, count(handler, 0)}
  end

  defp count(handler, total) do
    receive do
      {:query, ^handler} -> count(handler, total + 1)
    after
      0 -> total
    end
  end
end
