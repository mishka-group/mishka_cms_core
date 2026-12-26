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

  defp write!(dir, name, source) do
    path = Path.join(dir, name)
    File.write!(path, source)
    path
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
               rule_when: nil,
               rule_on: nil,
               alone: false,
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

    test "carries a rule that holds for some input as plain data, on both twins' map" do
      maps =
        [domains: [Shop], rules: [{Article, :update, {:ask, when: [title: ["Draft", "Final"]]}}]]
        |> Actions.declare!()
        |> Actions.derive()
        |> named()

      assert %{
               action: :update,
               master_action: :master_update,
               rule: :ask,
               rule_when: %{title: ["Draft", "Final"]}
             } = maps["shop:article:update"]

      assert %{rule: nil, rule_when: nil} = maps["shop:article:create"]
    end

    test "carries what the record is beside what the call sets, each on its own" do
      derive = fn rule ->
        [domains: [Shop], rules: [rule]]
        |> Actions.declare!()
        |> Actions.derive()
        |> named()
      end

      both = {Article, :update, {:ask, when: [title: ["Final"]], on: [title: ["Live"]]}}

      assert %{rule: :ask, rule_when: %{title: ["Final"]}, rule_on: %{title: ["Live"]}} =
               derive.(both)["shop:article:update"]

      # `publish` takes no title: only the article it is about says it.
      assert %{action: :publish, master_action: :master_publish, rule: :person} =
               map =
               derive.({Article, :publish, {:person, on: [title: ["Live"]]}})[
                 "shop:article:publish"
               ]

      assert {map.rule_when, map.rule_on} == {nil, %{title: ["Live"]}}
    end

    test "carries a change that runs alone though nothing takes it back" do
      maps =
        [domains: [Shop], rules: [{Article, :update, :alone}]]
        |> Actions.declare!()
        |> Actions.derive()
        |> named()

      assert %{alone: true, rule: nil, rule_when: nil, rule_on: nil} = maps["shop:article:update"]
      assert %{alone: false} = maps["shop:article:publish"]
    end

    test "refuses a rule about the record that no record could answer" do
      for {rule, message} <- [
            {{Article, :update, {:ask, on: [nothing: ["x"]]}}, ~r/not a public attribute/},
            {{Article, :update, {:ask, on: [site_id: ["no uuid"]]}}, ~r/which it never is/},
            {{Article, :create, {:ask, on: [title: ["x"]]}}, ~r/only an update/},
            {{Article, :tally, {:ask, on: [title: ["x"]]}}, ~r/only an update/},
            {{Article, :update, {:ask, on: []}}, ~r/rule/},
            {{Article, :update, {:ask, on: [title: ["x"]], on: [title: ["y"]]}}, ~r/rule/},
            {{Article, :update, {:alone, on: [title: ["x"]]}}, ~r/rule/}
          ] do
        assert_raise ArgumentError, message, fn ->
          Actions.declare!(domains: [Shop], rules: [rule])
        end
      end
    end

    test "refuses a conditional rule on an input the action does not take, or with no values" do
      for {rule, message} <- [
            {{Article, :update, {:ask, when: [site_id: ["x"]]}},
             ~r/not an input the action takes/},
            {{Article, :publish, {:ask, when: [title: ["x"]]}},
             ~r/not an input the action takes/},
            {{Article, :update, {:ask, when: [title: []]}}, ~r/rule/},
            {{Article, :update, {:ask, when: []}}, ~r/rule/},
            {{Article, :update, {:sometimes, when: [title: ["x"]]}}, ~r/rule/},
            {{Article, :update, {:ask, when: [title: ["x"]], also: true}}, ~r/rule/}
          ] do
        assert_raise ArgumentError, message, fn ->
          Actions.declare!(domains: [Shop], rules: [rule])
        end
      end
    end

    test "serves a generic action declared in reads as a read, and any other as it is" do
      read =
        [domains: [Shop], reads: [{Article, [:tally]}]] |> Actions.declare!() |> Actions.derive()

      plain = [domains: [Shop]] |> Actions.declare!() |> Actions.derive()

      assert %{type: :read, action: :tally} = named(read)["shop:article:tally"]
      assert %{type: :action} = named(plain)["shop:article:tally"]
      assert %{type: :action} = named(read)["shop:article:purge"]
    end

    test "refuses a read that is not a generic action, is skipped, or names no action" do
      for {opts, message} <- [
            {[reads: [{Article, [:publish]}]], ~r/only a generic one/},
            {[reads: [{Article, [:retire]}]], ~r/not its actions/},
            {[reads: [{Article, :tally}]], ~r/each read is/},
            {[reads: [{Article, [:tally]}], skip: [{Article, [:tally], "by a person"}]],
             ~r/which it skips/}
          ] do
        assert_raise ArgumentError, message, fn -> Actions.declare!([domains: [Shop]] ++ opts) end
      end
    end

    test "serves a generic action declared in changes as a change, and refuses any other" do
      change =
        [domains: [Shop], changes: [{Article, [:master_purge]}]]
        |> Actions.declare!()
        |> Actions.derive()

      assert %{type: :update, master_action: :master_purge} = named(change)["shop:article:purge"]
      assert %{type: :action} = named(change)["shop:article:tally"]

      for {opts, message} <- [
            {[changes: [{Article, [:publish]}]], ~r/only a generic one is declared a change/},
            {[changes: [{Article, :master_purge}]], ~r/each change is/},
            {[
               changes: [{Article, [:master_purge]}],
               skip: [{Article, [:master_purge], "by a person"}]
             ], ~r/which it skips/}
          ] do
        assert_raise ArgumentError, message, fn -> Actions.declare!([domains: [Shop]] ++ opts) end
      end
    end

    test "opens a resource's actions with no tenant to staff when declared in staff, and no other" do
      staff =
        [domains: [Shop], staff: [{Shelf, [:read]}]] |> Actions.declare!() |> Actions.derive()

      assert %{open_to: :staff} = named(staff)["shop:shelf:read"]
      assert %{open_to: :master} = named(staff)["shop:shelf:create"]
    end

    test "refuses a staff entry on a resource with a tenant, a skipped action or no action" do
      for {opts, message} <- [
            {[staff: [{Article, [:read]}]], ~r/whose tenant opens it already/},
            {[staff: [{Shelf, [:retire]}]], ~r/not its actions/},
            {[staff: [{Shelf, :read}]], ~r/each staff entry is/},
            {[staff: [{Shelf, [:read]}], skip: [{Shelf, [:read], "by a person"}]],
             ~r/which it skips/}
          ] do
        assert_raise ArgumentError, message, fn -> Actions.declare!([domains: [Shop]] ++ opts) end
      end
    end

    @tag :tmp_dir
    test "waits for a domain compiled in the same project, with no require", %{tmp_dir: dir} do
      consolidated = Code.get_compiler_option(:ignore_already_consolidated)
      Code.put_compiler_option(:ignore_already_consolidated, true)
      on_exit(fn -> Code.put_compiler_option(:ignore_already_consolidated, consolidated) end)

      plugin =
        write!(dir, "a_plugin.ex", """
        defmodule MishkaCmsCore.Test.SameProject.AgentActions do
          use MishkaCmsCore.Agent.Actions, domains: [MishkaCmsCore.Test.SameProject]
        end
        """)

      domain =
        write!(dir, "b_domain.ex", """
        defmodule MishkaCmsCore.Test.SameProject do
          use Ash.Domain, validate_config_inclusion?: false
          MishkaCmsCore.Test.SameProject.Probe.ready()

          resources do
            resource MishkaCmsCore.Test.SameProject.Note
          end
        end
        """)

      resource =
        write!(dir, "c_note.ex", """
        Code.ensure_compiled(MishkaCmsCore.Test.SameProject)

        defmodule MishkaCmsCore.Test.SameProject.Probe do
          def ready, do: :ok
        end

        defmodule MishkaCmsCore.Test.SameProject.Note do
          use Ash.Resource, domain: MishkaCmsCore.Test.SameProject

          actions do
            read :read, primary?: true, description: "Reads notes"
          end

          attributes do
            uuid_primary_key :id
          end
        end
        """)

      assert {:ok, _modules, _diagnostics} =
               Kernel.ParallelCompiler.compile([plugin, domain, resource],
                 return_diagnostics: true
               )

      assert ["same_project:note:read"] =
               [MishkaCmsCore.Test.SameProject, AgentActions]
               |> Module.concat()
               |> apply(:declaration, [])
               |> Actions.derive()
               |> Enum.map(& &1.name)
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
      refute_received {[:mishka_cms, :agent_actions, :derived], ^ref, _, %{plugin: Plugin}}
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

    test "fails on a site user's action that only reads its master twin's description" do
      report = Actions.report(Plugin)

      assert "shop:article:read" in report.borrowed
      refute "shop:article:read" in report.undescribed
      refute "shop:article:publish" in report.borrowed
      refute "shop:shelf:read" in report.borrowed

      assert ExUnit.CaptureIO.capture_io(:stderr, fn ->
               AgentActionsCase.described!(Plugin, :listed)
             end) =~ ~r/master twin's:\n(  .*\n)*  shop:article:read/

      assert_raise ExUnit.AssertionError, ~r/master twin's.*shop:article:read/s, fn ->
        AgentActionsCase.described!(Plugin, :required)
      end
    end

    test "fails on a site user's action whose own summary speaks of a master" do
      report = Actions.report(Plugin)

      assert "shop:article:tally" in report.for_masters
      refute "shop:article:read" in report.for_masters
      refute "shop:article:purge" in report.for_masters
      refute "shop:article:publish" in report.for_masters

      assert_raise ExUnit.AssertionError, ~r/speaks of a master.*shop:article:tally/s, fn ->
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
