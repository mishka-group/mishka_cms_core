# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.RuntimeSectionRulesTest.Writes do
  @moduledoc """
  The holders, records and writes that `MishkaCmsCore.Runtime.RuntimeSectionRulesTest` and its
  modules of one code-bearing type each share.
  """
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaCmsCore.Runtime.{
    Component,
    ErrorPage,
    ErrorPageDraft,
    JsHook,
    Languages,
    Layout,
    LayoutDraft,
    MediaCategory,
    Page,
    PageDraft,
    Redirect,
    Stylesheet,
    Translation
  }

  alias MishkaCmsCore.Runtime.States.TranslationsState

  @api %{shared: %{admin_surface: :api}}
  @builder %{page_code: :builder}
  @helper %{"name" => "money", "args" => "cents", "code" => "cents / 100"}
  @handler %{"name" => "save", "code" => "{:noreply, socket}"}

  # A holder of `names`: an admin of a site of its own, with that site.
  def holder(names) do
    site = create_site!()
    %{site: site, actor: create_user_with_permissions!(names, site_id: site.id)}
  end

  # The holder each write of `resource` runs as: one for the whole test, or, for an error page, a
  # new one each time, since a site holds one error page.
  def holders(ErrorPage, names), do: fn -> holder(names) end

  def holders(_resource, names) do
    holder = holder(names)
    fn -> holder end
  end

  # `write` run as `holder` on `surface`, given its site and the options to write with; what came
  # back is `:allowed`, `:refused` by a policy, or the result itself.
  def as(%{site: site, actor: actor}, surface, write),
    do: answer(write.(site, [actor: actor, tenant: site.id] ++ on(surface)))

  def on(:dashboard), do: []
  def on(:api), do: [context: @api]

  def built(opts), do: Keyword.put(opts, :context, @builder)

  def answer({:ok, _result}), do: :allowed
  def answer({:error, %Ash.Error.Forbidden{}}), do: :refused
  def answer(other), do: other

  # A number no other write on the node uses, of six digits at least, so a name made from it is as
  # long as a name must be however early in the run it is taken.
  def n,
    do:
      [:positive] |> System.unique_integer() |> Integer.to_string() |> String.pad_leading(6, "0")

  def restorable?(resource), do: Ash.Resource.Info.action(resource, :restore_version_api) != nil

  # A record the system wrote, for a holder to change.
  def system!(Page, site), do: create_page!(site_id: site.id)
  def system!(Layout, site), do: create_layout!(site_id: site.id)
  def system!(Component, site), do: create_component!(site_id: site.id)
  def system!(ErrorPage, site), do: create_error_page!(site_id: site.id)
  def system!(JsHook, site), do: create_js_hook!(site_id: site.id)

  # A stylesheet the system wrote, written as the builder writes its rows: the row is the same, and
  # `StylesheetCompiles` runs no Tailwind build for a fixture whose CSS no test reads.
  def system!(Stylesheet, site) do
    Ash.create!(Stylesheet, %{name: "s#{n()}", content: ".a { color: red; }", format: :css},
      action: :create,
      tenant: site.id,
      authorize?: false,
      context: @builder
    )
  end

  # The system writes no Elixir, so a draft it wrote carries markup alone.
  def draft!(draft, site) do
    Ash.create!(draft, Map.delete(coded(draft), :events),
      action: :create,
      tenant: site.id,
      authorize?: false
    )
  end

  # A record with a version before its latest, and that version.
  def versioned!(resource, site) do
    record = system!(resource, site)
    record = Ash.update!(record, details(resource), tenant: site.id, authorize?: false)

    version =
      resource
      |> Module.concat(Version)
      |> Ash.Query.filter(version_source_id == ^record.id)
      |> Ash.Query.sort(version_inserted_at: :asc)
      |> Ash.read!(authorize?: false, page: false)
      |> List.first()

    {record, version}
  end

  # A new record carrying no code; a new stylesheet or hook carries its content, which is code.
  def plain(Page), do: %{name: "p#{n()}", title: "P", path: "/p#{n()}"}
  def plain(Layout), do: %{name: "l#{n()}", path: "/l#{n()}"}
  def plain(Component), do: %{name: "c#{n()}"}
  def plain(ErrorPage), do: %{name: "e#{n()}"}
  def plain(resource), do: coded(resource)

  # A change to no code.
  def details(resource) when resource in [Stylesheet, JsHook], do: %{description: "d#{n()}"}
  def details(_resource), do: %{priority: 7}

  # A new record carrying code of each kind the type holds.
  def coded(Page),
    do: %{
      name: "p#{n()}",
      title: "P",
      path: "/p#{n()}",
      template: "<div>typed</div>",
      events: [@handler]
    }

  def coded(Layout),
    do: %{
      name: "l#{n()}",
      path: "/l#{n()}",
      template: "<main>{@inner_content}</main>",
      helpers: [@helper]
    }

  def coded(Component), do: %{name: "c#{n()}", template: "<b>typed</b>", helpers: [@helper]}

  def coded(ErrorPage),
    do: %{
      name: "e#{n()}",
      root_layout_template: "<div>{@inner_content}</div>",
      error_pages: [%{"status" => 404, "template" => "<p>typed</p>"}],
      helpers: [@helper]
    }

  def coded(Stylesheet), do: %{name: "s#{n()}", content: ".typed { color: red; }", format: :css}
  def coded(JsHook), do: %{name: "h#{n()}", content: "console.log('typed');", format: :js}

  def coded(PageDraft),
    do: %{
      name: "d#{n()}",
      title: "D",
      path: "/d#{n()}",
      template: "<div>typed</div>",
      events: [@handler]
    }

  def coded(LayoutDraft),
    do: %{name: "d#{n()}", path: "/d#{n()}", template: "<main>{@inner_content}</main>"}

  def coded(ErrorPageDraft),
    do: %{name: "d#{n()}", path: "/d#{n()}", root_layout_template: "<div>{@inner_content}</div>"}

  # Code changed on a record the system wrote.
  def recoded(Page), do: %{template: "<div>edited</div>", events: [@handler]}
  def recoded(Layout), do: %{template: "<section>{@inner_content}</section>"}
  def recoded(Component), do: %{template: "<i>edited</i>", helpers: [@helper]}

  def recoded(ErrorPage),
    do: %{error_pages: [%{"status" => 404, "template" => "<p>edited</p>"}]}

  def recoded(Stylesheet), do: %{content: ".edited { color: blue; }"}
  def recoded(JsHook), do: %{content: "console.log('edited');"}

  def create(resource, attrs, opts) do
    resource
    |> Ash.Changeset.for_create(:create, attrs, opts)
    |> Ash.create()
  end

  def edit(record, attrs, opts) do
    record
    |> Ash.Changeset.for_update(:update, attrs, opts)
    |> Ash.update()
  end

  def destroy(record, opts) do
    record
    |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
    |> Ash.destroy(return_destroyed?: true)
  end

  def restore({record, version}, opts) do
    record.__struct__
    |> Ash.ActionInput.for_action(
      :restore_version_api,
      %{id: record.id, version_id: version.id},
      opts
    )
    |> Ash.run_action()
  end

  # EVERY WRITE OF A SECTION, each run by `as/3`.
  def writes(:media) do
    [
      fn _site, opts -> create(MediaCategory, %{name: "m#{n()}"}, opts) end,
      &edit(create_media_category!(site_id: &1.id), %{name: "m#{n()}"}, &2),
      &destroy(create_media_category!(site_id: &1.id), &2),
      &edit(create_media!(site_id: &1.id), %{description: "d#{n()}"}, &2),
      &destroy(create_media!(site_id: &1.id), &2)
    ]
  end

  def writes(:translation) do
    [
      &create(Translation, %{key: forgotten(&1), language: language(&1), value: "v"}, &2),
      &edit(registered!(&1), %{value: "v"}, &2),
      &destroy(registered!(&1), &2)
    ]
  end

  def writes(:redirect) do
    [
      fn _site, opts -> create(Redirect, %{from_path: "/r#{n()}", to: "/new"}, opts) end,
      &edit(create_redirect!(site_id: &1.id), %{to: "/r#{n()}"}, &2),
      &destroy(create_redirect!(site_id: &1.id), &2)
    ]
  end

  def language(site), do: site.id |> Languages.site() |> hd()

  def registered!(site) do
    Ash.create!(
      Translation,
      %{key: forgotten(site), language: language(site), site_id: site.id},
      action: :register,
      authorize?: false
    )
  end

  # A word with a value reaches the translations cache, which outlives the test's rollback.
  def forgotten(site) do
    key = "Rules #{n()}"
    language = language(site)
    ExUnit.Callbacks.on_exit(fn -> TranslationsState.put(site.id, language, key, nil) end)
    key
  end
end

alias MishkaCmsCore.Runtime.{Component, ErrorPage, JsHook, Layout, Page, Stylesheet}

# The six code-bearing types, each in a module of its own so they run beside each other: the section
# that writes each on either surface, and another section.
for {resource, own, api_own, other, api_other} <- [
      {Page, "admin:dashboard:runtime:page", "admin:api:runtime:page",
       "admin:dashboard:runtime:layout", "admin:api:runtime:layout"},
      {Layout, "admin:dashboard:runtime:layout", "admin:api:runtime:layout",
       "admin:dashboard:runtime:component", "admin:api:runtime:component"},
      {Component, "admin:dashboard:runtime:component", "admin:api:runtime:component",
       "admin:dashboard:runtime:error_page", "admin:api:runtime:error_page"},
      {ErrorPage, "admin:dashboard:runtime:error_page", "admin:api:runtime:error_page",
       "admin:dashboard:runtime:stylesheet", "admin:api:runtime:stylesheet"},
      {Stylesheet, "admin:dashboard:runtime:stylesheet", "admin:api:runtime:stylesheet",
       "admin:dashboard:runtime:js_hook", "admin:api:runtime:js_hook"},
      {JsHook, "admin:dashboard:runtime:js_hook", "admin:api:runtime:js_hook",
       "admin:dashboard:runtime:page", "admin:api:runtime:page"}
    ] do
  defmodule Module.concat(
              MishkaCmsCore.Runtime.RuntimeSectionRulesTest,
              List.last(Module.split(resource))
            ) do
    @moduledoc """
    Who writes a #{inspect(resource)}, on each surface: see
    `MishkaCmsCore.Runtime.RuntimeSectionRulesTest`.
    """
    use MishkaCmsCore.DataCase, async: true

    import MishkaCmsCore.Runtime.RuntimeSectionRulesTest.Writes

    @moduletag :capture_log

    describe "#{inspect(resource)}" do
      for {names, surface, writes?} <- [
            {[own], :dashboard, true},
            {["admin:dashboard:code"], :dashboard, true},
            {["admin:dashboard:runtime:*"], :dashboard, true},
            {["admin:dashboard:*"], :dashboard, true},
            {[other], :dashboard, false},
            {[api_own, "admin:api:code"], :dashboard, false},
            {[api_own], :api, true},
            {["admin:api:code"], :api, true},
            {["admin:api:runtime:*"], :api, true},
            {["admin:api:*"], :api, true},
            {[api_other], :api, false},
            {[own, "admin:dashboard:code"], :api, false}
          ] do
        @resource resource
        @names names
        @surface surface
        @expected if(writes?, do: :allowed, else: :refused)

        test "#{Enum.join(names, " + ")} on the #{surface}: a create, the details, a destroy and a restore are #{@expected}" do
          holder = holders(@resource, @names)

          assert as(holder.(), @surface, fn _site, opts ->
                   create(@resource, plain(@resource), opts)
                 end) ==
                   @expected

          assert as(holder.(), @surface, &edit(system!(@resource, &1), details(@resource), &2)) ==
                   @expected

          assert as(holder.(), @surface, &destroy(system!(@resource, &1), &2)) == @expected

          if restorable?(@resource) do
            assert as(holder.(), @surface, &restore(versioned!(@resource, &1), &2)) == @expected
          end
        end

        test "#{Enum.join(names, " + ")} on the #{surface}: code is #{@expected}" do
          holder = holders(@resource, @names)

          assert as(holder.(), @surface, fn _site, opts ->
                   create(@resource, coded(@resource), opts)
                 end) ==
                   @expected

          assert as(holder.(), @surface, &edit(system!(@resource, &1), recoded(@resource), &2)) ==
                   @expected
        end
      end
    end
  end
end

defmodule MishkaCmsCore.Runtime.RuntimeSectionRulesTest do
  @moduledoc """
  Who writes each runtime section, on each surface.

  Pages, layouts, components, error pages, stylesheets and JS hooks carry code. Each is created,
  updated, destroyed and restored — its code included — by a holder of its own section or of code,
  `admin:<surface>:runtime:<type>` or `admin:<surface>:code`, and by the wildcards above them.
  Another section writes none of it, and a name of one surface writes nothing on the other. A draft
  is written as its document is. What the builder generates into a stylesheet is written by any
  builder's type.

  Media, translations, redirects and the Activity log carry no code: their own section writes them,
  and reads the log. Code writes none of them. Sites are written by masters, through `SiteState`,
  so their rules are in the sync `MishkaCmsCore.Runtime.RuntimeSectionSiteRulesTest`.

  Each code-bearing type is tested in a module of its own (`RuntimeSectionRulesTest.Page` and the
  others), so the types run beside each other; drafts, builder stylesheets, the other sections and
  the log are tested here. The writes of one test share one holder and its site, except an error
  page's: a site holds one error page, so each of its writes takes a holder on a site of its own.
  """
  use MishkaCmsCore.DataCase, async: true

  import MishkaCmsCore.Runtime.RuntimeSectionRulesTest.Writes

  alias MishkaCmsCore.Activity.ActivityEntry
  alias MishkaCmsCore.Runtime.{ErrorPageDraft, LayoutDraft, PageDraft, Stylesheet}

  @moduletag :capture_log

  # A DRAFT IS WRITTEN AS ITS DOCUMENT IS.
  @drafts [
    {PageDraft, "admin:dashboard:runtime:page", "admin:api:runtime:page",
     "admin:dashboard:runtime:layout"},
    {LayoutDraft, "admin:dashboard:runtime:layout", "admin:api:runtime:layout",
     "admin:dashboard:runtime:page"},
    {ErrorPageDraft, "admin:dashboard:runtime:error_page", "admin:api:runtime:error_page",
     "admin:dashboard:runtime:page"}
  ]

  for {draft, own, api_own, other} <- @drafts do
    describe "#{inspect(draft)}" do
      for {names, surface, writes?} <- [
            {[own], :dashboard, true},
            {["admin:dashboard:code"], :dashboard, true},
            {[other], :dashboard, false},
            {[api_own], :dashboard, false},
            {[api_own], :api, true},
            {["admin:api:code"], :api, true},
            {[own], :api, false}
          ] do
        @draft draft
        @names names
        @surface surface
        @expected if(writes?, do: :allowed, else: :refused)

        test "#{Enum.join(names, " + ")} on the #{surface}: a draft's label and a destroy are #{@expected}" do
          holder = holder(@names)

          assert as(holder, @surface, &edit(draft!(@draft, &1), %{label: "renamed"}, &2)) ==
                   @expected

          assert as(holder, @surface, &destroy(draft!(@draft, &1), &2)) == @expected
        end

        test "#{Enum.join(names, " + ")} on the #{surface}: a draft's code is #{@expected}" do
          assert as(holder(@names), @surface, fn _site, opts ->
                   create(@draft, coded(@draft), opts)
                 end) ==
                   @expected
        end
      end
    end
  end

  # WHAT THE BUILDER GENERATES INTO A STYLESHEET — element CSS, reusable classes, design tokens —
  # every builder shares, so any builder's type writes it; every other stylesheet stays the
  # stylesheet section's and code's.
  describe "a stylesheet the builder writes" do
    for {names, writes?} <- [
          {["admin:dashboard:runtime:page"], true},
          {["admin:dashboard:runtime:layout"], true},
          {["admin:dashboard:runtime:component"], true},
          {["admin:dashboard:runtime:error_page"], true},
          {["admin:dashboard:runtime:stylesheet"], true},
          {["admin:dashboard:code"], true},
          {["admin:dashboard:runtime:js_hook"], false},
          {["admin:dashboard:runtime:media"], false}
        ] do
      @names names
      @expected if(writes?, do: :allowed, else: :refused)

      test "#{Enum.join(names, " + ")}: its details are #{@expected}" do
        assert as(holder(@names), :dashboard, fn site, opts ->
                 edit(system!(Stylesheet, site), details(Stylesheet), built(opts))
               end) == @expected
      end

      test "#{Enum.join(names, " + ")}: its CSS is #{@expected}" do
        holder = holder(@names)

        assert as(holder, :dashboard, fn _site, opts ->
                 create(Stylesheet, coded(Stylesheet), built(opts))
               end) == @expected

        assert as(holder, :dashboard, fn site, opts ->
                 edit(system!(Stylesheet, site), recoded(Stylesheet), built(opts))
               end) == @expected
      end
    end

    test "a builder's type writes no stylesheet the builder did not" do
      holder = holder(["admin:dashboard:runtime:page"])

      assert as(holder, :dashboard, &edit(system!(Stylesheet, &1), details(Stylesheet), &2)) ==
               :refused

      assert as(holder, :dashboard, fn _site, opts ->
               create(Stylesheet, coded(Stylesheet), opts)
             end) ==
               :refused
    end
  end

  # MEDIA, TRANSLATIONS AND REDIRECTS ARE WRITTEN BY THEIR OWN SECTION; CODE PLAYS NO PART.
  @sections [
    {:media, "admin:dashboard:runtime:media", "admin:api:runtime:media"},
    {:translation, "admin:dashboard:runtime:translation", "admin:api:runtime:translation"},
    {:redirect, "admin:dashboard:runtime:redirect", "admin:api:runtime:redirect"}
  ]

  for {section, own, api_own} <- @sections do
    describe "the #{section} section" do
      for {names, surface, writes?} <- [
            {[own], :dashboard, true},
            {["admin:dashboard:runtime:*"], :dashboard, true},
            {["admin:dashboard:*"], :dashboard, true},
            {["admin:dashboard:code"], :dashboard, false},
            {["admin:dashboard:runtime:page"], :dashboard, false},
            {[api_own], :dashboard, false},
            {[api_own], :api, true},
            {["admin:api:*"], :api, true},
            {["admin:api:code"], :api, false},
            {[own], :api, false}
          ] do
        @section section
        @names names
        @surface surface
        @expected if(writes?, do: :allowed, else: :refused)

        test "#{Enum.join(names, " + ")} on the #{surface}: every write is #{@expected}" do
          holder = holder(@names)

          for write <- writes(@section) do
            assert as(holder, @surface, write) == @expected
          end
        end
      end
    end
  end

  describe "the Activity log" do
    for {names, surface, reads?} <- [
          {["admin:dashboard:runtime:activity"], :dashboard, true},
          {["admin:dashboard:runtime:*"], :dashboard, true},
          {["admin:dashboard:*"], :dashboard, true},
          {["admin:dashboard:code"], :dashboard, false},
          {["admin:dashboard:runtime:page"], :dashboard, false},
          {["admin:api:runtime:activity"], :dashboard, false},
          {["admin:api:runtime:activity"], :api, true},
          {["admin:api:code"], :api, false},
          {["admin:dashboard:runtime:activity"], :api, false}
        ] do
      @names names
      @surface surface
      @expected if(reads?, do: :allowed, else: :refused)

      test "#{Enum.join(names, " + ")} on the #{surface}: a read is #{@expected}" do
        assert as(holder(@names), @surface, fn _site, opts ->
                 ActivityEntry
                 |> Ash.Query.for_read(:read, %{gervaz_filters: %{}})
                 |> Ash.Query.set_context(Keyword.get(opts, :context, %{}))
                 |> Ash.read(actor: opts[:actor], page: [offset: 0, limit: 5])
               end) == @expected
      end
    end
  end
end
