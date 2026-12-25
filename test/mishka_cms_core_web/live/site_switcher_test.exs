# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.SiteSwitcherTest do
  @moduledoc """
  The master's site switcher in the admin top bar (`MishkaCmsCore.Layouts.SiteSwitcher`): drawn
  for a master on every admin page of a CMS with two sites or more, never for a site user and
  never on a CMS with one site. A pick is kept (`MishkaCmsCore.Accounts.AdminSite`), the page it
  was made on shows that site alone, and another open page of the same master follows it live. It
  lists the sites a page at a time (Show more), searches them on the server, keeps All sites and the
  pick at the top, and every row it draws went through `"topbar:sites"`.
  """
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Factory, only: [create_component!: 1, create_site!: 1]
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Layouts.SiteSwitcher
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Sidebar.Counts

  alias MishkaCmsCore.Test.Plugins.{
    SiteSwitcherCountProbe,
    SiteSwitcherProbe,
    SiteSwitcherSearchProbe
  }

  alias MishkaInstaller.Event.{Event, EventHandler}

  @components "/admin/dashboard/runtime/components"
  @layouts "/admin/dashboard/runtime/layouts"
  @settings "/admin/dashboard/settings"
  @await 5_000

  setup :serve_localhost!

  defp other_site! do
    site = create_site!(name: "second-site", host: "second.test", active: true)
    cache_site(site)
    site
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view, @await)
    view
  end

  # The path and the query a pick sent `view` to: a table that writes its sort in the address
  # keeps it (`AdminSite.here/1`).
  defp went_to(view) do
    {to, _flash} = assert_redirect(view)
    uri = URI.parse(to)
    {uri.path, URI.decode_query(uri.query || "")}
  end

  describe "on a CMS with two sites" do
    setup %{site: site} do
      other = other_site!()
      mine = create_component!(site_id: site.id, name: "host-only-component")
      theirs = create_component!(site_id: other.id, name: "second-only-component")
      master = create_admin("picking-master@example.com")
      conn = log_in(build_conn_for_host("localhost"), master)
      %{conn: conn, master: master, other: other, mine: mine, theirs: theirs}
    end

    test "a master has it on a core page, with All sites and a row for each site", ctx do
      view = open(ctx.conn, @components)

      assert has_element?(view, "[data-testid=site-switcher-name]", "All sites")
      assert has_element?(view, "[data-testid=site-switcher-all]", "2 sites, seen as master")
      assert has_element?(view, "[data-testid=site-switcher-site-#{ctx.site.id}]", ctx.site.name)
      assert has_element?(view, "[data-testid=site-switcher-site-#{ctx.other.id}]", "second.test")

      view |> form("#admin-site-switcher-search", %{query: "second"}) |> render_change()
      refute has_element?(view, "[data-testid=site-switcher-site-#{ctx.site.id}]")
      assert has_element?(view, "[data-testid=site-switcher-site-#{ctx.other.id}]")
    end

    test "opening it focuses its search box", ctx do
      view = open(ctx.conn, @components)

      click = view |> element("[data-testid=site-switcher-button]") |> render()
      assert click =~ "&quot;focus&quot;,{&quot;to&quot;:&quot;#admin-site-switcher-query&quot;}"

      assert has_element?(
               view,
               "input#admin-site-switcher-query[data-testid=site-switcher-search]"
             )
    end

    test "a master has it on a page that does not follow the pick", ctx do
      view = open(ctx.conn, @settings)
      assert has_element?(view, "[data-testid=site-switcher-button]")
    end

    test "its button is 40px on a narrow phone, as the bar's other buttons", ctx do
      view = open(ctx.conn, @components)

      assert has_element?(
               view,
               "[data-testid=site-switcher-button][class*='max-[560px]:size-10!']"
             )
    end

    test "All sites shows every site's rows; a pick shows that site's alone", ctx do
      view = open(ctx.conn, @components)
      assert has_element?(view, "#components-table_components-#{ctx.mine.id}")
      assert has_element?(view, "#components-table_components-#{ctx.theirs.id}")

      view |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()
      assert {@components, %{"components_sort" => _sort}} = went_to(view)
      assert AdminSite.chosen(ctx.master) == ctx.other.id

      view = open(ctx.conn, @components)
      assert has_element?(view, "[data-testid=site-switcher-name]", "second-site")
      assert has_element?(view, "#components-table_components-#{ctx.theirs.id}")
      refute has_element?(view, "#components-table_components-#{ctx.mine.id}")
    end

    test "a pick on one open page moves the master's other open page with it", ctx do
      components = open(ctx.conn, @components)
      layouts = open(ctx.conn, @layouts)

      components |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()

      assert {@layouts, %{"layouts_sort" => _sort}} = went_to(layouts)
    end

    test "a pick on the settings page keeps the tab its address holds", ctx do
      view = open(ctx.conn, @settings <> "?tab=general")
      view |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()
      assert_redirect(view, @settings <> "?tab=general")
    end

    test "the settings page opens on the picked site", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.other.id)
      view = open(ctx.conn, @settings)
      assert has_element?(view, "[data-testid=site-switcher-name]", "second-site")
      assert has_element?(view, ~s(#scope-picker[data-value="#{ctx.other.id}"]))
    end

    test "a site user never has it", ctx do
      admin = create_admin("site-admin@example.com", ctx.site.id)
      conn = log_in(build_conn_for_host("localhost"), admin)

      view = open(conn, @components)
      refute has_element?(view, "[data-testid=site-switcher]")
    end
  end

  # NAMES IN THE READER'S ALPHABET (`Localized.sort_by/3`): an accented name sits beside its
  # letter, where a code-point sort would put it after `z`.
  # A site's name is a slug in the table, so the cache holds these three as a renamed site would read.
  test "lists sites by name in the admin's alphabet" do
    sites =
      for {name, n} <- Enum.with_index(["Zoe", "élan", "eagle"]) do
        site = %{id: Ash.UUID.generate(), name: name, host: "alphabet-#{n}.test"}
        :ok = SiteState.save(Map.merge(site, %{priority: 100, active: true, master: false}))
        on_exit(fn -> SiteState.delete(site.id) end)
        site
      end

    ids = MapSet.new(sites, & &1.id)
    :ok = MishkaCmsCore.Runtime.Languages.speak("en")

    names =
      for %{id: id, name: name} <- SiteSwitcher.page("", nil, 0, 100).sites,
          MapSet.member?(ids, id),
          do: name

    assert names == ["eagle", "élan", "Zoe"]
  end

  describe "on a CMS with more sites than a page" do
    setup do
      other = other_site!()

      many =
        for n <- 1..(SiteSwitcher.per_page() + 1) do
          number = String.pad_leading("#{n}", 2, "0")
          site = create_site!(name: "site-#{number}", host: "site-#{number}.test", active: true)
          cache_site(site)
          site
        end

      master = create_admin("paging-master@example.com")
      conn = log_in(build_conn_for_host("localhost"), master)
      %{conn: conn, master: master, other: other, many: many, last: List.last(many)}
    end

    test "shows a page, Show more adds the next under it and goes at the end", ctx do
      view = open(ctx.conn, @components)

      assert listed(view) == SiteSwitcher.per_page()
      assert has_element?(view, "[data-testid=site-switcher-all]", "13 sites, seen as master")
      assert has_element?(view, row(ctx.other))
      refute has_element?(view, row(ctx.last))

      more(view)

      assert listed(view) == 13
      assert has_element?(view, row(ctx.other))
      assert has_element?(view, row(ctx.last))
      refute has_element?(view, "[data-testid=site-switcher-more]")
    end

    test "the search narrows by name and host, pages the same way and says when none holds it",
         ctx do
      view = open(ctx.conn, @components)

      search(view, "SITE-")
      assert listed(view) == SiteSwitcher.per_page()
      refute has_element?(view, row(ctx.other))
      more(view)
      assert listed(view) == SiteSwitcher.per_page() + 1
      refute has_element?(view, "[data-testid=site-switcher-more]")

      search(view, "#{ctx.last.name}.test")
      assert listed(view) == 1
      assert has_element?(view, row(ctx.last))

      search(view, "no-such-site")
      assert listed(view) == 0
      assert has_element?(view, "[data-testid=site-switcher-empty]")
      assert has_element?(view, "[data-testid=site-switcher-all]")

      search(view, "")
      assert listed(view) == SiteSwitcher.per_page()
      refute has_element?(view, "[data-testid=site-switcher-empty]")
    end

    test "All sites and the pick stay at the top whatever the page or the search", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.last.id)
      view = open(ctx.conn, @components)

      assert has_element?(view, "[data-testid=site-switcher-name]", ctx.last.name)
      assert has_element?(view, ~s(#{row(ctx.last)}[aria-selected="true"]))
      assert listed(view) == SiteSwitcher.per_page()

      search(view, "second")
      assert has_element?(view, "[data-testid=site-switcher-all]")
      assert has_element?(view, row(ctx.last))
      assert has_element?(view, row(ctx.other))

      search(view, "")
      more(view)
      assert view |> render() |> count(row(ctx.last)) == 1
    end

    test "a site loaded by Show more is picked like any other", ctx do
      view = open(ctx.conn, @components)
      more(view)

      view |> element(row(ctx.last)) |> render_click()
      assert {@components, _query} = went_to(view)
      assert AdminSite.chosen(ctx.master) == ctx.last.id
    end

    test "every row is decorated on topbar:sites, also after Show more and a search", ctx do
      started!(SiteSwitcherProbe, SiteSwitcher.event())

      view = open(ctx.conn, @components)
      assert has_element?(view, row(ctx.other), "decorated second-site")
      assert has_element?(view, "[data-testid=site-switcher-all-count]", "42")

      more(view)
      assert has_element?(view, row(ctx.last), "decorated #{ctx.last.name}")
      assert has_element?(view, "[data-testid=site-switcher-site-#{ctx.last.id}-count]", "7")

      search(view, ctx.last.name)
      assert has_element?(view, row(ctx.last), "decorated #{ctx.last.name}")
    end

    test "a number of the menu that moves decorates the rows again and keeps the search", ctx do
      started!(SiteSwitcherCountProbe, SiteSwitcher.event())
      on_exit(fn -> Counts.put("probe.sites", 0) end)
      last = "[data-testid=site-switcher-site-#{ctx.last.id}-count]"

      view = open(ctx.conn, @components)
      search(view, ctx.last.name)
      assert has_element?(view, last, "0")

      Counts.put("probe.sites", 12)
      # The count server has sent its broadcast once it answers a call.
      :sys.get_state(Counts)
      render(view)

      assert has_element?(view, last, "12")
      assert has_element?(view, "[data-testid=site-switcher-all-count]", "12")
      assert listed(view) == 1
    end

    test "a search also lists the sites a plugin matches on topbar:sites:search, paged the same way",
         ctx do
      matched = [ctx.other | ctx.many]
      :persistent_term.put(SiteSwitcherSearchProbe, Enum.map(matched, & &1.id))
      started!(SiteSwitcherSearchProbe, SiteSwitcher.search_event())
      on_exit(fn -> :persistent_term.erase(SiteSwitcherSearchProbe) end)

      view = open(ctx.conn, @components)

      search(view, "store-line")
      assert listed(view) == SiteSwitcher.per_page()
      refute has_element?(view, "[data-testid=site-switcher-site-#{ctx.site.id}]")
      refute has_element?(view, "[data-testid=site-switcher-empty]")

      more(view)
      assert listed(view) == length(matched)
      assert has_element?(view, row(ctx.other))
      assert has_element?(view, row(ctx.last))
      refute has_element?(view, "[data-testid=site-switcher-more]")

      search(view, "second")
      assert listed(view) == 1
      assert has_element?(view, row(ctx.other))
    end
  end

  defp started!(plugin, event) do
    {:ok, _} =
      Event.write(%{name: plugin, event: event, extension: :mishka_installer, status: :started})

    :ok = EventHandler.do_compile(event, :start, false)
    on_exit(fn -> Event.unregister(:name, plugin, false) end)
  end

  defp row(site), do: "[data-testid=site-switcher-site-#{site.id}]"

  defp more(view), do: view |> element("[data-testid=site-switcher-more]") |> render_click()

  defp search(view, query),
    do: view |> form("#admin-site-switcher-search", %{query: query}) |> render_change()

  defp listed(view), do: view |> render() |> count("#admin-site-switcher-rows [role=option]")

  defp count(html, selector),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> Enum.count()

  test "a CMS with one site draws no switcher", %{conn: conn} do
    view = open(conn, @components)
    refute has_element?(view, "[data-testid=site-switcher]")
  end
end
