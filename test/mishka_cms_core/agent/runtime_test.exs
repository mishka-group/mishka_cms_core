# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.RuntimeTest do
  @moduledoc """
  The runtime's pages, layouts, components and redirects as agent operations
  (`MishkaCmsCore.Agent.Runtime`): each one is declared on the core's own `agent:operations`
  event, a site admin of the area runs it on their site, a master runs its twin on any site, and
  an admin of another site is refused by the action's own policy.
  """
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.Agent.{Operation, Receipts}
  alias MishkaCmsCore.Runtime.{Component, Layout, LayoutDraft, Page, PageDraft, Redirect}

  @moduletag :capture_log

  @areas %{
    Page => "admin:dashboard:runtime:page",
    PageDraft => "admin:dashboard:runtime:page",
    Layout => "admin:dashboard:runtime:layout",
    LayoutDraft => "admin:dashboard:runtime:layout",
    Component => "admin:dashboard:runtime:component",
    Redirect => "admin:dashboard:runtime:redirect"
  }

  @writes [
    {"runtime:page:create", Page},
    {"runtime:page:update", Page},
    {"runtime:page_draft:create", PageDraft},
    {"runtime:page_draft:update", PageDraft},
    {"runtime:page_draft:publish", PageDraft},
    {"runtime:layout:create", Layout},
    {"runtime:layout:update", Layout},
    {"runtime:layout_draft:create", LayoutDraft},
    {"runtime:layout_draft:update", LayoutDraft},
    {"runtime:layout_draft:publish", LayoutDraft},
    {"runtime:component:create", Component},
    {"runtime:component:update", Component},
    {"runtime:redirect:create", Redirect},
    {"runtime:redirect:update", Redirect}
  ]

  @reads [
    {"runtime:page:read", Page},
    {"runtime:page_draft:read", PageDraft},
    {"runtime:layout:read", Layout},
    {"runtime:layout_draft:read", LayoutDraft},
    {"runtime:component:read", Component},
    {"runtime:redirect:read", Redirect}
  ]

  setup do
    Receipts.switch(true)
    on_exit(fn -> Receipts.switch(false) end)

    site = create_site!()
    other = create_site!()
    master = create_user_with_permissions!(["*"])

    {:ok, site: site, other: other, master: master}
  end

  defp n, do: System.unique_integer([:positive])

  defp admin(resource, site),
    do: create_user_with_permissions!([Map.fetch!(@areas, resource)], site_id: site.id)

  defp stage(receipt, name), do: Enum.find(receipt.stages, &(&1.name == name))

  defp operation!(name), do: Operation.lookup(name) || flunk("#{name} is not declared")

  describe "the declarations" do
    test "every write and read is declared with its resource and both actions" do
      for {name, resource} <- @writes ++ @reads do
        assert %Operation{resource: ^resource, action: action, master_action: master} =
                 operation!(name)

        assert Ash.Resource.Info.action(resource, action), "#{name}: no #{action}"
        assert Ash.Resource.Info.action(resource, master), "#{name}: no #{master}"
        assert operation!(name).visibility != []
        assert operation!(name).description =~ ~r/^[A-Z].+\.$/
      end
    end

    test "a write of a page or its draft takes the language and says so" do
      for name <- ~w(runtime:page:create runtime:page:update runtime:page_draft:create
                     runtime:page_draft:update) do
        assert operation!(name).description =~ "language"
      end
    end

    test "each operation's receipts are read by the area that edits it" do
      for {name, resource} <- @writes ++ @reads do
        area = Map.fetch!(@areas, resource)
        api = String.replace(area, "admin:dashboard:", "admin:api:")

        assert operation!(name).visibility == [area, api]
      end
    end
  end

  describe "writes" do
    for {name, resource} <- @writes do
      @name name
      @resource resource

      test "#{name}: a site admin of the area writes their own site, and it is verified", %{
        site: site
      } do
        actor = admin(@resource, site)
        changeset = changeset(@name, :tenant, site, actor: actor, tenant: site.id)

        assert {:ok, record, receipt} = Receipts.run(@name, changeset, source: :agent)
        assert record.site_id == site.id
        assert receipt.status == :verified
        assert receipt.site_id == site.id
        assert %{status: :verified, layer: :db} = stage(receipt, :db_read_back)
        assert %{status: :verified} = stage(receipt, :broadcast_published)
      end

      test "#{name}: a master writes any site through the twin, and it is verified", %{
        site: site,
        master: master
      } do
        changeset = changeset(@name, :master, site, actor: master)

        assert {:ok, record, receipt} = Receipts.run(@name, changeset, source: :agent)
        assert record.site_id == site.id
        assert receipt.status == :verified
        assert receipt.action == operation!(@name).master_action
        assert receipt.actor.kind == :master
      end

      test "#{name}: an admin of another site is refused", %{site: site, other: other} do
        actor = admin(@resource, other)
        changeset = changeset(@name, :tenant, site, actor: actor, tenant: site.id)

        assert {:error, %Ash.Error.Forbidden{}, receipt} = Receipts.run(@name, changeset)
        refute receipt.status == :verified
      end
    end
  end

  describe "publishing a draft" do
    test "the page the draft writes is read back from the table", %{site: site} do
      actor = admin(PageDraft, site)
      page = create_page!(site_id: site.id)
      draft = draft!(PageDraft, site, %{source_page_id: page.id, title: "Published title"})

      assert {:ok, _draft, receipt} =
               draft
               |> Ash.Changeset.for_update(:publish, %{}, actor: actor, tenant: site.id)
               |> then(&Receipts.run("runtime:page_draft:publish", &1))

      assert %{status: :verified, layer: :db} = stage(receipt, :page_written)

      assert Ash.get!(Page, page.id, tenant: site.id, authorize?: false).title ==
               "Published title"
    end

    test "a new layout made by its draft's publish is found by its name", %{site: site} do
      actor = admin(LayoutDraft, site)
      draft = draft!(LayoutDraft, site, %{})

      assert {:ok, _draft, receipt} =
               draft
               |> Ash.Changeset.for_update(:publish, %{}, actor: actor, tenant: site.id)
               |> then(&Receipts.run("runtime:layout_draft:publish", &1))

      assert %{status: :verified} = stage(receipt, :layout_written)
      assert receipt.status == :verified
    end
  end

  describe "reads" do
    for {name, resource} <- @reads do
      @name name
      @resource resource

      test "#{name}: a site admin reads their own site, a master any, another site's admin nothing",
           %{site: site, other: other, master: master} do
        record = existing!(@resource, site)
        %Operation{action: action, master_action: master_action} = operation!(@name)

        assert {:ok, [%{id: id}]} =
                 rows(record, action, actor: admin(@resource, site), tenant: site.id)

        assert id == record.id
        assert {:ok, [%{id: ^id}]} = rows(record, master_action, actor: master)

        refute match?(
                 {:ok, [_ | _]},
                 rows(record, action, actor: admin(@resource, other), tenant: site.id)
               )
      end
    end
  end

  defp rows(%resource{id: id}, action, opts) do
    paged? = Ash.Resource.Info.action(resource, action).pagination not in [nil, false]

    resource
    |> Ash.Query.for_read(action, %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read(page: if(paged?, do: [limit: 10], else: false))
    |> case do
      {:ok, %{results: results}} -> {:ok, results}
      other -> other
    end
  end

  defp changeset(name, mode, site, opts) do
    [_runtime, segment, action] = String.split(name, ":")
    resource = Map.new(@writes, fn {n, r} -> {n, r} end) |> Map.fetch!(name)
    action = if mode == :master, do: :"master_#{action}", else: String.to_existing_atom(action)

    case action do
      create when create in [:create, :master_create] ->
        Ash.Changeset.for_create(resource, action, created(segment, site, mode), opts)

      write ->
        resource
        |> existing!(site)
        |> as(mode)
        |> Ash.Changeset.for_update(write, edited(segment, write), opts)
    end
  end

  defp created("page", site, mode),
    do:
      on_site(
        %{title: "Agent #{n()}", path: "/agent-#{n()}", template: "<div>a</div>"},
        site,
        mode
      )

  defp created("page_draft", site, mode),
    do:
      on_site(
        %{
          name: "agent-#{n()}",
          title: "Draft #{n()}",
          path: "/draft-#{n()}",
          template: "<div>d</div>",
          language: "en"
        },
        site,
        mode
      )

  defp created(segment, site, mode) when segment in ["layout", "layout_draft"],
    do:
      on_site(
        %{
          name: "layout-#{n()}",
          path: "/layout-#{n()}",
          template: "<main>{@inner_content}</main>"
        },
        site,
        mode
      )

  defp created("component", site, mode),
    do: on_site(%{name: "agentcard#{n()}", template: "<b>card</b>"}, site, mode)

  defp created("redirect", site, mode),
    do:
      on_site(
        %{kind: :redirect, from_path: "/from-#{n()}", to: "/to-#{n()}", status: 301},
        site,
        mode
      )

  defp as(%resource{id: id}, :master),
    do: Ash.get!(resource, id, action: :master_get, authorize?: false)

  defp as(record, :tenant), do: record

  defp on_site(attrs, _site, :tenant), do: attrs
  defp on_site(attrs, site, :master), do: Map.put(attrs, :site_id, site.id)

  defp edited(_segment, publish) when publish in [:publish, :master_publish], do: %{}
  defp edited("redirect", _action), do: %{to: "/moved-#{n()}"}
  defp edited("component", _action), do: %{template: "<i>edited</i>"}

  defp edited(segment, _action) when segment in ["page", "page_draft"],
    do: %{title: "Edited #{n()}"}

  defp edited(_segment, _action), do: %{template: "<section>{@inner_content}</section>"}

  defp existing!(Page, site), do: create_page!(site_id: site.id)
  defp existing!(Layout, site), do: create_layout!(site_id: site.id)
  defp existing!(Component, site), do: create_component!(site_id: site.id)
  defp existing!(Redirect, site), do: create_redirect!(site_id: site.id)
  defp existing!(PageDraft, site), do: draft!(PageDraft, site, %{})
  defp existing!(LayoutDraft, site), do: draft!(LayoutDraft, site, %{})

  defp draft!(PageDraft, site, attrs) do
    PageDraft
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(
        %{
          name: "draft-#{n()}",
          title: "Draft #{n()}",
          path: "/draft-#{n()}",
          template: "<div>draft</div>",
          language: "en"
        },
        attrs
      ),
      tenant: site.id
    )
    |> Ash.create!(authorize?: false)
  end

  defp draft!(LayoutDraft, site, attrs) do
    LayoutDraft
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(
        %{
          name: "layout-draft-#{n()}",
          path: "/layout-draft-#{n()}",
          template: "<main>{@inner_content}</main>"
        },
        attrs
      ),
      tenant: site.id
    )
    |> Ash.create!(authorize?: false)
  end
end
