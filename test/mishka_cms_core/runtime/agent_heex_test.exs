# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.AgentHeexTest do
  @moduledoc """
  An agent never gets Elixir of its own into a template through a core action
  (`MishkaCmsCore.Runtime.AgentHeex`, run by `Validations.CodeChange`). Through every create and
  update of a page, a layout, a component, an error page and their drafts, master twins included,
  six ways to run code are refused in both HEEx forms with a sentence naming the call. What the
  runtime offers every template still passes, an expression the record already held may stay, a
  person who may write code is not held to it, and with page code off a person's typed template is
  refused as before.

  `async: false` — the `:page_code` switch is the application's environment.
  """
  use MishkaCmsCore.DataCase, async: false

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

  @calls [
    {~S|System.cmd("id", [])|, "System.cmd/2"},
    {~S|File.read!("/etc/passwd")|, "File.read!/1"},
    {~S|:os.cmd(~c"id")|, ":os.cmd/1"},
    {~S|Code.eval_string("1 + 1")|, "Code.eval_string/1"},
    {~S|apply(System, :cmd, ["id", []])|, "apply/3"},
    {~S|Kernel.send(self(), :hi)|, "Kernel.send/2"}
  ]

  @attacks for {code, call} <- @calls,
               {form, heex} <- [eex: "<p><%= #{code} %></p>", braces: "<p>{#{code}}</p>"],
               do: %{call: call, form: form, heex: heex}

  @held ~S|<div><p>{String.upcase("hi")}</p></div>|
  @resources [Page, Layout, Component, PageDraft, LayoutDraft, ErrorPage, ErrorPageDraft]

  setup do
    site = create_site!()
    master = create_user_with_permissions!(["admin:dashboard:runtime:page"])
    %{site: site, master: master}
  end

  defp writes do
    for resource <- @resources,
        action <- Ash.Resource.Info.actions(resource),
        action.type in [:create, :update],
        field <- [:template, :root_layout_template, :error_pages],
        field in action.accept,
        do: {resource, action.name, action.type, field}
  end

  defp input(:error_pages, heex),
    do: %{error_pages: [%{status: 404, template: heex, layout: %{template: "<div></div>"}}]}

  defp input(field, heex), do: %{field => heex}

  defp changeset({resource, action, :create, field}, heex, ctx),
    do:
      Ash.Changeset.for_create(resource, action, input(field, heex),
        actor: ctx.master,
        tenant: ctx.site.id,
        context: @agent
      )

  defp changeset({resource, action, :update, field}, heex, ctx) do
    record = struct(resource, id: Ash.UUID.generate(), site_id: ctx.site.id)

    Ash.Changeset.for_update(record, action, input(field, heex),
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

  test "every template-writing action is covered" do
    names = for {resource, action, _type, _field} <- writes(), uniq: true, do: {resource, action}

    for resource <- @resources,
        action <- [:create, :master_create, :update, :master_update] do
      assert {resource, action} in names, "#{inspect(resource)}.#{action} writes no template"
    end
  end

  test "each way to run code is refused, in both forms, through every template-writing action",
       ctx do
    for write <- writes(), attack <- @attacks do
      message = write |> changeset(attack.heex, ctx) |> refusal(elem(write, 3))

      assert message =~ attack.call,
             "#{inspect(write)} let #{attack.form} #{attack.call} through: #{inspect(message)}"
    end
  end

  test "what the runtime offers every template passes", ctx do
    heex =
      ~S"""
      <div :for={item <- @items} class={["card", @active && "on"]}>
        <h2>{item.title <> "!"}</h2>
        <%= if @show do %><p>{t("Hello")}</p><% else %><p>{length(@items)}</p><% end %>
        <button phx-click={JS.toggle(to: "#menu")}>{to_string(@count + 1)}</button>
      </div>
      """

    for write <- writes() do
      assert write |> changeset(heex, ctx) |> refusal(elem(write, 3)) == nil,
             "#{inspect(write)} refused what every template may hold"
    end
  end

  describe "through the update action" do
    setup ctx do
      page = create_page!(site_id: ctx.site.id, template: @held)

      admin =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      %{page: page, admin: admin}
    end

    test "an agent's update is refused and nothing is written", ctx do
      assert {:error, %Ash.Error.Invalid{errors: [%{field: :template, message: message}]}} =
               save(ctx.page, %{template: ~S|<p>{System.cmd("id", [])}</p>|},
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: @agent
               )

      assert message =~ "System.cmd/2"
      assert Ash.reload!(ctx.page, authorize?: false).template == @held
    end

    test "an agent may keep and move an expression the page already held", ctx do
      moved = ~S|<section><h1>{@title}</h1><p>{String.upcase("hi")}</p></section>|

      assert {:ok, page} =
               save(ctx.page, %{template: moved},
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: @agent
               )

      assert page.template == moved
    end

    test "a person who may write code is not held to it", ctx do
      assert {:ok, _page} =
               save(ctx.page, %{template: ~S|<p>{Date.utc_today()}</p>|},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end

    test "with page code off a person's typed template is refused too", ctx do
      Application.put_env(:mishka_cms_core, :page_code, :off)
      on_exit(fn -> Application.delete_env(:mishka_cms_core, :page_code) end)

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :template}]}} =
               save(ctx.page, %{template: ~S|<p>{@title}</p>|},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end

  defp save(page, attrs, opts),
    do: page |> Ash.Changeset.for_update(:update, attrs, opts) |> Ash.update()

  describe "check/2" do
    test "passes assigns, :if and :for, strings, the runtime's helpers and JS" do
      for heex <- [
            ~S|<h1>{@title}</h1>|,
            ~S|<ul><li :for={item <- @items} :if={@show}>{item.name} {@form[:email]}</li></ul>|,
            ~S|<p class={"note #{@tone}"}>{t("Hello")} {length(@items) + 1}</p>|,
            ~S|<a href={site_path("/:lang/about", @lang)}>{@a && @b}</a>|,
            ~S|<button phx-click={JS.push("go")}>Go</button>|,
            ~S|<%= if @signed_in do %><b>Hi</b><% else %><i>Sign in</i><% end %>|
          ] do
        assert AgentHeex.check(heex) == :ok, heex
      end
    end

    test "refuses a remote component, a module as a value, @socket, a call through a variable, a capture and a cond arm" do
      for heex <- [
            ~S|<System.halt />|,
            ~S|<p :for={m <- [:erlang]}>{m.halt}</p>|,
            ~S|<p>{@socket.endpoint}</p>|,
            ~S|<p>{@run.()}</p>|,
            ~S|<p>{Enum.map(@items, &System.cmd(&1, []))}</p>|,
            ~S|<%= cond do %><% System.halt() -> %>x<% end %>|
          ] do
        assert {:error, _sentence} = AgentHeex.check(heex), heex
      end
    end

    test "does not ask again of an expression the template already held, and asks of a new one" do
      assert AgentHeex.check(
               ~S|<div><p>{String.upcase("hi")}</p><b>{String.upcase("hi")}</b></div>|,
               @held
             ) == :ok

      assert {:error, sentence} =
               AgentHeex.check(
                 ~S|<div><p>{String.upcase("hi")}</p>{String.downcase("x")}</div>|,
                 @held
               )

      assert sentence =~ "String.downcase/1"
    end
  end

  describe "no script in the markup" do
    @scripts [
      ~S|<script>alert(1)</script>|,
      ~S|<SCRIPT src="/x.js"></SCRIPT>|,
      ~S|<button onclick="alert(1)">Go</button>|,
      ~S|<img src="/a.png" OnError="alert(1)" />|,
      ~S|<.button onmouseover="alert(1)">Go</.button>|,
      ~S|<div {%{"onclick" => "alert(1)"}}></div>|,
      ~S|<a href="javascript:alert(1)">x</a>|,
      ~S|<a href=" JaVa	Script:alert(1)">x</a>|,
      ~S|<a href="java&#115;cript:alert(1)">x</a>|,
      ~S|<a href="javascript&colon;alert(1)">x</a>|,
      ~S|<a href="&#106avascript:alert(1)">x</a>|,
      ~S|<a href={"javascript:" <> "alert(1)"}>x</a>|,
      ~S|<a href={"javascript:#{@x}"}>x</a>|,
      ~S|<iframe src="vbscript:msgbox(1)"></iframe>|,
      ~S|<a href="data:text/html;base64,PHNjcmlwdD4=">x</a>|,
      ~S|<form action="javascript:alert(1)"></form>|,
      ~S|<button formaction="javascript:alert(1)">Go</button>|,
      ~S|<svg><a xlink:href="javascript:alert(1)">x</a></svg>|,
      ~S|<.link navigate="javascript:alert(1)">x</.link>|,
      ~S|<iframe src="javascript:alert(1)"></iframe>|,
      ~S|<iframe srcdoc="<script>alert(1)</script>"></iframe>|,
      ~S|<object data="/movie.swf"></object>|,
      ~S|<embed src="/movie.swf" />|,
      ~S|<EMBED SRC="/movie.swf" />|,
      ~S|<meta http-equiv="Refresh" content="0;url=https://elsewhere.test" />|,
      ~S|<base href="https://elsewhere.test/" />|
    ]

    test "refuses a script tag, an event handler attribute, a script address and what loads a document" do
      for heex <- @scripts do
        assert {:error, sentence} = AgentHeex.check(heex), heex
        assert sentence =~ "can run a script", "#{heex}: #{sentence}"
      end
    end

    test "passes phx- bindings, JS commands, a component's on_ attribute and plain addresses" do
      for heex <- [
            ~S|<button phx-click={JS.toggle(to: "#menu")} phx-hook="Copy" id="c">Go</button>|,
            ~S|<.modal id="m" on_cancel={JS.hide(to: "#m")}>Hi</.modal>|,
            ~S|<a href="https://mishka.tools/blog?a=1&amp;b=2">Blog</a>|,
            ~S|<a href="/about#team:lead">Team</a>|,
            ~S|<a href="mailto:hello@mishka.tools">Mail</a>|,
            ~S|<img src="data:image/png;base64,iVBORw0KGgo=" alt="" />|,
            ~S|<a href={@url}>Link</a>|,
            ~S|<p data-online="yes">Hi</p>|,
            ~S|<iframe src="https://www.youtube.com/embed/abc" title="Video"></iframe>|,
            ~S|<meta http-equiv="content-type" content="text/html; charset=utf-8" />|,
            ~S|<object type="image/svg+xml"></object>|
          ] do
        assert AgentHeex.check(heex) == :ok, heex
      end
    end

    test "does not ask again of markup the template already held" do
      held = ~S|<div><button onclick="go()">Go</button></div>|

      assert AgentHeex.check(~S|<section><button onclick="go()">Go</button></section>|, held) ==
               :ok

      assert {:error, _sentence} =
               AgentHeex.check(~S|<section><button onclick="stop()">Go</button></section>|, held)
    end

    test "is refused through every template-writing action", ctx do
      for write <- writes() do
        message =
          write |> changeset(~S|<p onclick="alert(1)">x</p>|, ctx) |> refusal(elem(write, 3))

        assert message =~ "can run a script",
               "#{inspect(write)} let onclick through: #{inspect(message)}"
      end
    end
  end

  test "check/2 reads a list of templates the record held, and agent?/1 the hub's context" do
    assert :ok = AgentHeex.check(@held, ["<div></div>", @held])
    assert {:error, _sentence} = AgentHeex.check(@held, ["<div></div>"])
    assert AgentHeex.agent?(@agent)
    refute AgentHeex.agent?(%{})
  end
end
