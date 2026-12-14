# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.AgentCodeTest do
  @moduledoc """
  An agent never writes Elixir into a code field through a core action (`Validations.CodeChange`,
  "An agent's writes"): every `code` of `events`, `infos` and `state`, a helper's `code` and
  `args`, a component's `body` and its `extra`'s `prelude` and clauses, through every create and
  update of a page, a layout, a component, an error page and their drafts, master twins included.
  Code the record already held may stay, move and be copied; removing it is allowed; a person who
  may write code is not held to it; and a component clause's template is held to the HEEx rule.
  """
  use MishkaCmsCore.DataCase, async: true

  alias MishkaCmsCore.Runtime.AgentHeex

  alias MishkaCmsCore.Runtime.{
    Component,
    ErrorPage,
    ErrorPageDraft,
    Layout,
    LayoutDraft,
    Page,
    PageDraft
  }

  @agent %{shared: %{hub: %{client_id: "agent"}}}
  @code ~S|System.cmd("id", [])|
  @resources [Page, Layout, Component, PageDraft, LayoutDraft, ErrorPage, ErrorPageDraft]

  @inputs [
    events: [%{name: "go", code: @code}],
    infos: [%{name: ":tick", code: @code}],
    state: [%{name: "who", code: @code}],
    helpers: [%{name: "run", args: "", code: @code}],
    helpers: [%{name: "run", args: ~S|cmd \\ System.cmd("id", [])|, code: "cmd"}],
    body: @code,
    extra: %{"prelude" => @code},
    extra: %{"clauses" => [%{"template" => "<p></p>", "body" => @code}]},
    extra: %{"clauses" => [%{"template" => "<p></p>", "guard" => @code}]},
    extra: %{"clauses" => [%{"template" => "<p></p>", "match" => "%{x: x}", "body" => "x"}]}
  ]

  setup do
    site = create_site!()
    master = create_user_with_permissions!(["admin:dashboard:runtime:page"])
    %{site: site, master: master}
  end

  defp writes do
    for resource <- @resources,
        action <- Ash.Resource.Info.actions(resource),
        action.type in [:create, :update],
        {field, value} <- @inputs,
        field in action.accept,
        do: {resource, action.name, action.type, field, value}
  end

  defp changeset({resource, action, :create, field, value}, ctx),
    do:
      Ash.Changeset.for_create(resource, action, %{field => value},
        actor: ctx.master,
        tenant: ctx.site.id,
        context: @agent
      )

  defp changeset({resource, action, :update, field, value}, ctx) do
    record = struct(resource, id: Ash.UUID.generate(), site_id: ctx.site.id)

    Ash.Changeset.for_update(record, action, %{field => value},
      actor: ctx.master,
      tenant: ctx.site.id,
      context: @agent
    )
  end

  defp refusal(changeset, field) do
    Enum.find_value(changeset.errors, fn
      %{field: ^field, message: message} when is_binary(message) -> message
      _other -> nil
    end)
  end

  test "every code field of every create and update is covered, master twins included" do
    names =
      for {resource, action, _type, field, _value} <- writes(),
          uniq: true,
          do: {resource, action, field}

    for resource <- @resources,
        action <- [:create, :master_create, :update, :master_update],
        field <- [:events, :infos, :state, :helpers, :body, :extra],
        Ash.Resource.Info.attribute(resource, field) do
      assert {resource, action, field} in names,
             "#{inspect(resource)}.#{action} takes no #{field}"
    end
  end

  test "new Elixir in any code field is refused, through every action", ctx do
    for {_resource, _action, _type, field, value} = write <- writes() do
      message = write |> changeset(ctx) |> refusal(field)

      assert message == AgentHeex.code_refusal(),
             "#{inspect(write)} let #{inspect(value)} through: #{inspect(message)}"
    end
  end

  test "the refusal says a person writes the code" do
    assert AgentHeex.code_refusal() =~ "a person writes it"
  end

  describe "a record that already holds code" do
    setup ctx do
      page =
        Page
        |> Ash.Changeset.for_create(
          :create,
          %{
            name: "Held",
            title: "Held",
            path: "/held-#{System.unique_integer([:positive])}",
            template: "<p>{@who}</p>",
            state: [%{name: "who", code: ~S|"world"|}],
            helpers: [%{name: "shout", args: "text", code: "String.upcase(text)"}]
          },
          tenant: ctx.site.id,
          context: %{page_code: :package}
        )
        |> Ash.create!(authorize?: false)

      admin =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      %{page: page, admin: admin}
    end

    test "an agent may keep, move and copy it, and remove it", ctx do
      moved = [%{name: "greeting", code: ~S|"world"|}, %{name: "again", code: ~S|"world"|}]

      assert {:ok, page} = agent_update(ctx, %{state: moved, template: "<p>{@greeting}</p>"})
      assert Enum.map(page.state, & &1.name) == ["greeting", "again"]

      assert {:ok, page} = agent_update(%{ctx | page: page}, %{state: [], helpers: []})
      assert page.state == []
      assert page.helpers == []
    end

    test "an agent's new code is refused and nothing is written", ctx do
      helpers = [%{name: "shout", args: "text", code: "String.upcase(text) <> File.read!(text)"}]

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :helpers, message: message}]}} =
               agent_update(ctx, %{helpers: helpers})

      assert message == AgentHeex.code_refusal()
      assert [%{code: "String.upcase(text)"}] = Ash.reload!(ctx.page, authorize?: false).helpers
    end

    test "a person who may write code is not held to it", ctx do
      assert {:ok, page} =
               ctx.page
               |> Ash.Changeset.for_update(
                 :update,
                 %{events: [%{name: "go", code: "{:noreply, socket}"}]},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()

      assert [%{name: "go"}] = page.events
    end
  end

  test "a component clause's template is held to the HEEx rule", ctx do
    extra = %{"clauses" => [%{"template" => ~S|<p>{File.read!("/etc/passwd")}</p>|}]}

    message =
      {Component, :create, :create, :extra, extra}
      |> changeset(ctx)
      |> refusal(:extra)

    assert message =~ "File.read!/1"
  end

  defp agent_update(ctx, attrs) do
    ctx.page
    |> Ash.Changeset.for_update(:update, attrs,
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: @agent
    )
    |> Ash.update()
  end
end
