# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.SiteRowsTest do
  @moduledoc """
  `SiteRows` in a page that holds nothing else: the sites come a page at a time and by name, a search
  and the switch for sites with a value of their own narrow them, and a press reaches the page's
  function only for a site and a key the list drew for that very user.
  """
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.ConnTest, only: [build_conn: 0]
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteRows
  alias Phoenix.LiveView.JS

  @endpoint MishkaCmsCore.TestEndpoint
  @await 5_000

  defmodule Host do
    @moduledoc "A page with the list alone. What its functions are asked goes to the test that opened it."
    use Phoenix.LiveView

    alias MishkaCmsCoreWeb.Live.Admin.Components.SiteRows

    @impl true
    def mount(_params, %{"test" => test, "user" => user} = session, socket) do
      {:ok, assign(socket, test: test, user: user, given: session["given"] || %{}, subject: 1)}
    end

    @impl true
    def handle_info({:assign, assigns}, socket), do: {:noreply, assign(socket, assigns)}

    def handle_info(:refresh, socket) do
      SiteRows.refresh("list")
      {:noreply, socket}
    end

    @impl true
    def render(assigns) do
      ~H"""
      <.live_component
        module={SiteRows}
        id="list"
        current_user={@user}
        subject={@subject}
        read={&read(@test, @given, &1)}
        among={@given[:among] && fn -> @given.among end}
        own={@given[:own] && fn -> @given.own end}
        own_label={@given[:own_label]}
        counted={@given[:counted] && fn total, own -> "#{total} listed, #{own} own" end}
        reset={@given[:answers] && (&answer(@test, @given, :reset, &1, &2))}
        act={@given[:answers] && (&answer(@test, @given, :act, &1, &2))}
      />
      """
    end

    defp read(test, given, sites) do
      send(test, {:read, Enum.map(sites, & &1.id)})

      case given[:fails] do
        true -> {:error, :down}
        _reads -> {:ok, Map.new(sites, &{&1.id, given[:row] || %{}})}
      end
    end

    defp answer(test, given, press, site_id, key) do
      send(test, {press, site_id, key})
      given.answers
    end
  end

  setup do
    snapshot = SiteState.snapshot()
    SiteState.clear()
    on_exit(fn -> SiteState.restore(snapshot) end)
    %{conn: build_conn(), master: %{id: Ash.UUID.generate(), site_id: nil}}
  end

  defp site!(name) do
    site = %{id: Ash.UUID.generate(), name: name, host: "#{name}.test"}
    :ok = SiteState.save(Map.merge(site, %{priority: 100, active: true, master: false}))
    site
  end

  defp sites!(count),
    do: for(n <- 1..count, do: site!("site-" <> String.pad_leading("#{n}", 2, "0")))

  defp open(conn, user, given \\ %{}) do
    {:ok, view, _html} =
      live_isolated(conn, Host, session: %{"test" => self(), "user" => user, "given" => given})

    render_async(view, @await)
    view
  end

  defp give(view, assigns) do
    send(view.pid, {:assign, assigns})
    render(view)
    render_async(view, @await)
  end

  defp press(view, id) do
    view |> element(id) |> render_click()
    render_async(view, @await)
  end

  defp search(view, words) do
    view |> form("#list-search", query: words) |> render_change()
    render_async(view, @await)
  end

  defp names(view), do: texts(view, "#list [data-role=site-name]")

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim() |> unmarked()))
  end

  defp row(site, rest \\ ""), do: "#list-site-#{site.id}#{rest}"

  defp value(attrs \\ %{}),
    do: Map.merge(%{key: "a.b", label: "Limit", text: "5", source: :own, reset?: true}, attrs)

  describe "the sites" do
    test "come by name, a page at a time, and each page is read once", ctx do
      sites = sites!(SiteRows.per_page() + 2)
      {first, rest} = Enum.split(sites, SiteRows.per_page())
      view = open(ctx.conn, ctx.master)

      assert names(view) == Enum.map(first, & &1.name)
      assert texts(view, "#list-counts") == ["12 sites"]
      ids = Enum.map(first, & &1.id)
      assert_received {:read, ^ids}

      press(view, "#list-more")
      assert names(view) == Enum.map(sites, & &1.name)
      refute has_element?(view, "#list-more")
      ids = Enum.map(rest, & &1.id)
      assert_received {:read, ^ids}
      refute_received {:read, _another}
    end

    test "are found by name and by address, and none says so", ctx do
      [_one, two | _rest] = sites!(3)
      view = open(ctx.conn, ctx.master)

      search(view, "TE-02")
      assert names(view) == [two.name]

      search(view, "site-02.test")
      assert names(view) == [two.name]

      search(view, "nowhere")
      assert has_element?(view, "#list-empty", "No site matches")

      search(view, "")
      assert length(names(view)) == 3
    end

    test "with a value of their own are counted, and listed alone", ctx do
      [_one, two | _rest] = sites!(3)
      view = open(ctx.conn, ctx.master, %{own: [two.id, Ash.UUID.generate()]})

      assert texts(view, "#list-counts") == ["3 sites, 1 with a value of their own"]
      assert has_element?(view, "#list-own-only[aria-pressed=false]", "Only sites with their own")

      press(view, "#list-own-only")
      assert names(view) == [two.name]
      assert has_element?(view, "#list-own-only[aria-pressed=true]")

      press(view, "#list-own-only")
      assert length(names(view)) == 3
    end

    test "may be named otherwise on the switch and the line that counts", ctx do
      [one | _rest] = sites!(2)
      given = %{own: [one.id], own_label: "Only paused sites", counted: true}
      view = open(ctx.conn, ctx.master, given)

      assert has_element?(view, "#list-own-only", "Only paused sites")
      assert texts(view, "#list-counts") == ["2 listed, 1 own"]
    end

    test "can be only some of them, which are all that is listed and counted", ctx do
      [_one, two, three | _rest] = sites!(4)
      view = open(ctx.conn, ctx.master, %{among: [three.id, two.id, Ash.UUID.generate()]})

      assert names(view) == [two.name, three.name]
      assert texts(view, "#list-counts") == ["2 sites"]
    end

    test "are one alone for a site's admin and for a master with a site picked", ctx do
      [one, two | _rest] = sites!(3)
      admin = %{id: Ash.UUID.generate(), site_id: one.id}
      assert ctx.conn |> open(admin) |> names() == [one.name]

      acting = ctx.master |> Map.put(:__metadata__, %{}) |> AdminSite.acting(two.id)
      assert AdminSite.master?(acting)
      assert ctx.conn |> open(acting) |> names() == [two.name]
    end

    test "are none for another site than the admin's own, and none for nobody", ctx do
      [one, two | _rest] = sites!(3)
      admin = %{id: Ash.UUID.generate(), site_id: one.id}

      assert ctx.conn |> open(admin, %{among: [two.id]}) |> names() == []
      assert SiteRows.sites(nil) == []
      assert SiteRows.sites(%{site_id: Ash.UUID.generate()}) == []
      refute AdminSite.master?(admin)
    end
  end

  describe "a row" do
    test "says each value, where it comes from, and that the site differs", ctx do
      [one | _rest] = sites!(1)

      row = %{
        values: [
          value(%{differs?: true}),
          value(%{key: "c", label: "Kept", text: "On", source: :every_site, reset?: false}),
          value(%{key: "d", label: "Held", text: "On", source: :held, reset?: false}),
          value(%{key: "e", label: "Plain", text: "2 machines", source: nil, reset?: false})
        ],
        problems: ["Nothing can be sent."]
      }

      view = open(ctx.conn, ctx.master, %{row: row, answers: :ok})

      assert texts(view, row(one, " [data-role=site-value-text]")) ==
               ["5", "On", "On", "2 machines"]

      assert texts(view, row(one, " [data-role=site-value-source]")) ==
               ["set on this site", "as every site", "held for every site"]

      assert has_element?(view, row(one, " [data-role=site-differs]"))
      assert has_element?(view, row(one, " [data-role=site-problem]"), "Nothing can be sent.")
      assert has_element?(view, row(one, "-reset-a-b"))
      refute has_element?(view, row(one, "-reset-c"))
    end

    test "draws a long text whole, copies one that says so, and links one with a path", ctx do
      [one | _rest] = sites!(1)
      long = String.duplicate("long words ", 60) |> String.trim()

      row = %{
        values: [
          value(%{text: long}),
          value(%{key: "address", label: "Address", text: "https://a.test/x", copy?: true}),
          value(%{key: "name", text: "Nightly", navigate: "/runs/1"})
        ]
      }

      view = open(ctx.conn, ctx.master, %{row: row})
      assert long in texts(view, row(one, " [data-role=site-value-text]"))

      assert view |> element(row(one, " [data-key=address]")) |> render() =~
               ~s(aria-label="Copy)

      refute view |> element(row(one, " [data-key='a.b']")) |> render() =~ ~s(aria-label="Copy)
      assert has_element?(view, row(one, " a[href='/runs/1']"), "Nightly")
    end

    test "with nothing else to say has one quiet sentence", ctx do
      [one | _rest] = sites!(1)
      view = open(ctx.conn, ctx.master, %{row: %{note: "Every limit is as on every site."}})

      assert has_element?(view, row(one, " [data-role=site-note]"), "Every limit is as on every")
      refute has_element?(view, row(one, " [data-role=site-value]"))
    end
  end

  describe "a press" do
    test "on Reset runs the page's own, says it, and reads the rows again", ctx do
      [one, two | _rest] = sites!(2)
      view = open(ctx.conn, ctx.master, %{row: %{values: [value()]}, answers: :ok})
      assert_received {:read, ids}

      press(view, row(one, "-reset-a-b"))
      {id, key} = {one.id, "a.b"}
      assert_received {:reset, ^id, ^key}
      assert_received {:read, ^ids}
      assert texts(view, "#list-said[role=status]") == ["“Limit” was reset on #{one.name}."]
      assert names(view) == [one.name, two.name]
    end

    test "on a button runs the page's own, asks first and may answer its own words", ctx do
      [one | _rest] = sites!(1)

      pause = %{key: "pause", label: "Pause", confirm: "Pause it?", tone: :danger}
      given = %{row: %{actions: [pause]}, answers: {:ok, "Paused."}}
      view = open(ctx.conn, ctx.master, given)

      assert has_element?(view, row(one, "-pause[data-confirm='Pause it?']"), "Pause")
      press(view, row(one, "-pause"))
      id = one.id
      assert_received {:act, ^id, "pause"}
      assert texts(view, "#list-said") == ["Paused."]
    end

    test "that is refused says why", ctx do
      [one | _rest] = sites!(1)
      given = %{row: %{values: [value()]}, answers: {:error, "Only a master may."}}
      view = open(ctx.conn, ctx.master, given)

      press(view, row(one, "-reset-a-b"))
      assert texts(view, "#list-said[role=alert]") == ["Only a master may."]
    end

    test "on a link or a command of the browser stays in the browser", ctx do
      [one | _rest] = sites!(1)

      actions = [
        %{key: "change", label: "Change", patch: "/limits?site=x"},
        %{key: "open", label: "Open", navigate: "/other"},
        %{key: "show", label: "Show", js: JS.show(to: "#dialog")},
        %{key: "pause", label: "Pause"}
      ]

      view = open(ctx.conn, ctx.master, %{row: %{actions: actions}})

      assert has_element?(view, row(one, "-change[href='/limits?site=x']"), "Change")
      assert has_element?(view, row(one, "-open[href='/other']"), "Open")
      assert has_element?(view, row(one, "-show[phx-click]"), "Show")
      refute has_element?(view, row(one, "-pause"))
    end

    test "never leaves the keyboard on a button the next read takes away", ctx do
      [one | _rest] = sites!(1)
      view = open(ctx.conn, ctx.master, %{row: %{values: [value()]}, answers: :ok})

      assert view |> element(row(one, "-reset-a-b")) |> render() =~ row(one)
      assert has_element?(view, row(one, "[tabindex='-1']"))
    end
  end

  describe "a press the browser made up" do
    setup ctx do
      [one, two | _rest] = sites!(12)
      far = site!("zz-far")

      given = %{
        row: %{
          values: [value(), value(%{key: "kept", reset?: false})],
          actions: [%{key: "pause", label: "Pause"}, %{key: "go", label: "Go", patch: "/x"}]
        },
        answers: :ok
      }

      Map.merge(ctx, %{one: one, two: two, far: far, given: given})
    end

    defp forge(view, event, site_id, key) do
      view |> with_target("#list") |> render_click(event, %{"site" => site_id, "key" => key})
      render_async(view, @await)
    end

    test "for a site or a key the list did not draw reaches nothing", ctx do
      view = open(ctx.conn, ctx.master, ctx.given)

      forge(view, "reset", ctx.far.id, "a.b")
      forge(view, "act", ctx.far.id, "pause")
      forge(view, "reset", ctx.one.id, "kept")
      forge(view, "reset", ctx.one.id, "pause")
      forge(view, "act", ctx.one.id, "a.b")
      forge(view, "act", ctx.one.id, "go")
      forge(view, "act", %{"id" => ctx.one.id}, ["pause"])

      refute_received {:reset, _site, _key}
      refute_received {:act, _site, _key}
      refute has_element?(view, "#list-said")
    end

    test "by a site's admin for another site reaches nothing", ctx do
      admin = %{id: Ash.UUID.generate(), site_id: ctx.one.id}
      view = open(ctx.conn, admin, ctx.given)
      assert names(view) == [ctx.one.name]

      forge(view, "reset", ctx.two.id, "a.b")
      forge(view, "act", ctx.two.id, "pause")
      refute_received {:reset, _site, _key}
      refute_received {:act, _site, _key}
    end

    test "for a row drawn before the user lost the site reaches nothing", ctx do
      view = open(ctx.conn, ctx.master, ctx.given)
      send(view.pid, {:assign, user: %{ctx.master | site_id: ctx.one.id}})

      forge(view, "reset", ctx.two.id, "a.b")
      forge(view, "act", ctx.two.id, "pause")
      refute_received {:reset, _site, _key}
      refute_received {:act, _site, _key}
    end
  end

  describe "the list" do
    test "starts over for another subject, and stays as it is for the same", ctx do
      sites!(12)
      view = open(ctx.conn, ctx.master)
      press(view, "#list-more")
      assert length(names(view)) == 12

      give(view, given: %{})
      assert length(names(view)) == 12

      give(view, subject: 2)
      assert length(names(view)) == 10
    end

    test "read again keeps the search and every row drawn", ctx do
      sites!(12)
      view = open(ctx.conn, ctx.master)
      press(view, "#list-more")
      site!("site-13")

      send(view.pid, :refresh)
      render(view)
      render_async(view, @await)
      assert length(names(view)) == 12
      assert texts(view, "#list-counts") == ["13 sites"]

      search(view, "site-1")
      give(view, given: %{})
      assert names(view) == ~w(site-10 site-11 site-12 site-13)
    end

    test "that can't be read says so", ctx do
      sites!(1)
      view = open(ctx.conn, ctx.master, %{fails: true})
      assert has_element?(view, "#list-failed[role=alert]", "The list could not be read.")
    end
  end
end
