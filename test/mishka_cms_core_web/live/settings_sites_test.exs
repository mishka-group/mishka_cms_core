# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.SettingsSitesTest do
  @moduledoc """
  The settings page for a master on All sites: every section of per-site settings lists every site
  with its value and where it comes from, a site's own value is changed and given back from there,
  and neither the value for every site nor another site's moves. A secret is only said to be set. A
  site's admin never has the list, and another site's id from them, in the address or in an event,
  reaches nothing.
  """
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Factory, only: [create_site!: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.{AdminSite, LiveSockets}
  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState, ViewerState}
  alias MishkaCmsCore.Settings
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteRows

  @path "/admin/dashboard/settings"
  @await 5_000
  @key "mailer.resend.api_key"

  setup :serve_localhost!

  setup %{site: site} do
    SettingsState.refresh()
    Settings.load_definitions()
    snapshot = SettingsState.snapshot()

    on_exit(fn ->
      :persistent_term.erase({Settings, :definitions})
      SettingsState.restore(snapshot)
    end)

    master = create_admin("sites-master@example.com")
    conn = log_in(build_conn_for_host(), master)
    %{conn: conn, master: master, site: site, other: site!("second-site")}
  end

  defp site!(name) do
    site = create_site!(name: name, host: "#{name}.test", active: true)
    cache_site(site)
    site
  end

  defp admin_conn(site) do
    email = "admin-#{System.unique_integer([:positive])}@example.com"
    log_in(build_conn_for_host(), create_admin(email, site.id))
  end

  # An offline site lets an admin through who the host's pipeline said is looking.
  defp let_through(conn, user) do
    viewer = Ash.load!(user, [:permissions], authorize?: false)
    ViewerState.remember(viewer)
    on_exit(fn -> ViewerState.forget(viewer.id) end)
    Plug.Conn.put_session(conn, :live_socket_id, LiveSockets.live_socket_id(viewer))
  end

  defp open(conn, query \\ "") do
    {:ok, view, _html} = live(conn, @path <> query)
    settle(view)
  end

  defp settle(view) do
    _handled = :sys.get_state(view.pid)
    render_async(view, @await)
    view
  end

  defp press(view, selector) when is_binary(selector), do: press(view, element(view, selector))

  defp press(view, element) do
    render_click(element)
    settle(view)
  end

  defp save(view, settings) do
    view |> form("#settings-form", settings: settings) |> render_submit()
    settle(view)
  end

  defp row(site, rest \\ ""), do: "#settings-sites-site-#{site.id}#{rest}"

  # What a site's row says for `key`: its text, and where that comes from.
  defp says(view, site, key) do
    node =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(row(site, ~s( [data-role="site-value"][data-key="#{key}"])))

    case LazyHTML.attribute(node, "data-source") do
      [source] -> {words(node, "[data-role=site-value-text]"), source}
      [] -> nil
    end
  end

  defp words(node, selector),
    do: node |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim() |> unmarked()

  defp forge_reset(view, site, key) do
    view
    |> with_target("#settings-sites")
    |> render_click("reset", %{"site" => site.id, "key" => key})

    settle(view)
  end

  describe "a master on All sites" do
    test "reads each site's value, or that it is as every site's or the default", ctx do
      {:ok, _} = Settings.put("site.tagline", "For all", site_id: nil)
      {:ok, _} = Settings.put("site.tagline", "Mine", site_id: ctx.site.id)
      view = open(ctx.conn, "?tab=general")

      assert has_element?(view, "#settings-form")
      assert says(view, ctx.site, "site.tagline") == {"Mine", "own"}
      assert says(view, ctx.other, "site.tagline") == {"For all", "every_site"}
      assert says(view, ctx.other, "site.title") == {"second-site", "own"}
      assert {_words, "default"} = says(view, ctx.other, "site.language_urls")
      assert has_element?(view, row(ctx.site, " [data-role=site-differs]"))
      assert unmarked(render(view)) =~ "2 sites, 2 with a value of their own"
    end

    test "changes one site's value from its row, and nothing else moves", ctx do
      {:ok, _} = Settings.put("site.tagline", "For all", site_id: nil)
      {:ok, _} = Settings.put("site.tagline", "Mine", site_id: ctx.site.id)

      view = open(ctx.conn, "?tab=general")
      view |> element(row(ctx.other, "-change")) |> render_click()
      assert_patch(view, @path <> "?tab=general&site=#{ctx.other.id}")
      assert has_element?(view, ~s(#scope-picker[data-value="#{ctx.other.id}"]))
      refute has_element?(view, "#settings-each-site")

      save(view, %{"site.tagline" => "Theirs"})
      assert Settings.get_own("site.tagline", nil, ctx.other.id) == "Theirs"
      assert Settings.get_own("site.tagline", nil, ctx.site.id) == "Mine"
      assert Settings.get_own("site.tagline", nil, nil) == "For all"

      press(view, "#settings-every-site")
      assert says(view, ctx.other, "site.tagline") == {"Theirs", "own"}
      assert says(view, ctx.site, "site.tagline") == {"Mine", "own"}
    end

    test "gives the inherited value back in one press, for that site alone", ctx do
      for {site, value} <- [{nil, "For all"}, {ctx.site, "Mine"}, {ctx.other, "Theirs"}],
          do: {:ok, _} = Settings.put("site.tagline", value, site_id: site && site.id)

      view = open(ctx.conn, "?tab=general")
      reset = row(ctx.other, "-reset-site-tagline")
      assert view |> element(reset) |> render() |> unmarked() =~ "the value for every site"

      press(view, reset)
      assert says(view, ctx.other, "site.tagline") == {"For all", "every_site"}
      refute has_element?(view, reset)
      assert says(view, ctx.site, "site.tagline") == {"Mine", "own"}
      assert Settings.get_own("site.tagline", nil, nil) == "For all"
      assert unmarked(render(view)) =~ "was reset on second-site"
    end

    test "changes the value for every site above the list, and the rows follow", ctx do
      {:ok, _} = Settings.put("site.tagline", "Mine", site_id: ctx.site.id)
      view = open(ctx.conn, "?tab=general")

      save(view, %{"site.tagline" => "New for all"})
      assert says(view, ctx.other, "site.tagline") == {"New for all", "every_site"}
      assert says(view, ctx.site, "site.tagline") == {"Mine", "own"}
    end

    test "sees a switch that holds every site, whatever a site says", ctx do
      {:ok, _} = Settings.put("cms.offline", true, site_id: ctx.other.id)
      view = open(ctx.conn, "?tab=general")
      assert says(view, ctx.other, "cms.offline") == {"On", "own"}
      assert says(view, ctx.site, "cms.offline") == {"Off", "default"}

      {:ok, _} = Settings.put("cms.offline", false, site_id: ctx.other.id)
      {:ok, _} = Settings.put("cms.offline", true, site_id: nil)
      view = ctx.conn |> let_through(ctx.master) |> open("?tab=general")
      assert says(view, ctx.other, "cms.offline") == {"On", "held"}
      assert says(view, ctx.site, "cms.offline") == {"On", "held"}
    end

    test "has one section of a tab at a time, and only settings a site may hold", ctx do
      view = open(ctx.conn, "?tab=general")
      assert has_element?(view, "#settings-site-sections button[aria-pressed=true]")
      assert says(view, ctx.site, "site.favicon") == nil

      view |> element("#settings-site-sections button", "App & home screen") |> render_click()
      settle(view)
      assert says(view, ctx.site, "site.favicon") == {"Empty", "default"}
      assert says(view, ctx.site, "site.tagline") == nil

      listed = for %{key: key} <- Settings.definitions("general"), do: key
      global = for %{scope: :master, key: key} <- Settings.definitions("general"), do: key
      assert "site.tagline" in listed
      assert global != []
      for key <- global, do: assert(says(view, ctx.site, key) == nil)
    end

    test "sees a secret as set or not set, and never what it is", ctx do
      {:ok, _} = Settings.put("mailer.provider", "resend", site_id: ctx.site.id)
      {:ok, _} = Settings.put("mailer.provider", "resend", site_id: ctx.other.id)
      {:ok, _} = Settings.put(@key, "re_hidden_9z9z", site_id: ctx.site.id)

      view = open(ctx.conn, "?tab=email")
      assert says(view, ctx.site, @key) == {"Set", "own"}
      assert says(view, ctx.other, @key) == {"Not set", "default"}
      refute has_element?(view, row(ctx.site, "-reset-mailer-resend-api_key"))
      refute render(view) =~ "9z9z"

      refute inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity) =~
               "9z9z"

      forge_reset(view, ctx.site, @key)
      assert Settings.secret(@key, ctx.site.id) == "re_hidden_9z9z"
    end

    test "reads on a site's row that it can send no email, or has a captcha without its keys",
         ctx do
      {:ok, _} = Settings.put("mailer.provider", "resend", site_id: ctx.other.id)
      {:ok, _} = Settings.put("mailer.provider", "dev_mailbox", site_id: ctx.site.id)
      {:ok, _} = Settings.put("security.captcha.provider", "turnstile", site_id: ctx.other.id)

      view = open(ctx.conn, "?tab=email")
      assert has_element?(view, row(ctx.other, " [data-role=site-problem]"), "missing its key")
      refute has_element?(view, row(ctx.site, " [data-role=site-problem]"))

      view = open(ctx.conn, "?tab=security")
      view |> element("#settings-site-sections button", "Captcha") |> render_click()
      settle(view)
      assert has_element?(view, row(ctx.other, " [data-role=site-problem]"))
      refute has_element?(view, row(ctx.site, " [data-role=site-problem]"))
    end

    test "finds a site by name, and goes on past the first page", ctx do
      for n <- 1..SiteRows.per_page(), do: site!("filler-#{n}")
      view = open(ctx.conn, "?tab=general")

      refute has_element?(view, row(ctx.other))
      press(view, "#settings-sites-more")
      assert has_element?(view, row(ctx.other))

      view |> form("#settings-sites-search", query: "second") |> render_change()
      settle(view)
      assert has_element?(view, row(ctx.other))
      refute has_element?(view, row(ctx.site))
    end

    test "gets the whole page for the same queries with two sites as with five", ctx do
      two = queries(fn -> open(ctx.conn, "?tab=general") end)
      for n <- 1..3, do: site!("more-#{n}")

      five =
        queries(fn ->
          view = open(ctx.conn, "?tab=general")
          assert has_element?(view, row(ctx.other))
        end)

      assert two > 0
      assert five == two
    end
  end

  describe "the address" do
    test "opens the tab for the site it names, and a tab keeps it", ctx do
      view = open(ctx.conn, "?tab=general&site=#{ctx.other.id}")
      assert has_element?(view, ~s(#scope-picker[data-value="#{ctx.other.id}"]))
      assert has_element?(view, ~s(#tab-email[href*="site=#{ctx.other.id}"]))
      assert has_element?(view, ~s(#settings-every-site[href="#{@path}?tab=general"]))
    end

    test "with no site there is opens where the page opens", ctx do
      for asked <- [Ash.UUID.generate(), "x", ""] do
        view = open(ctx.conn, "?tab=general&site=#{asked}")
        assert has_element?(view, ~s(#scope-picker[data-value="global"]))
      end
    end

    test "still leads to every site for a master who picked one in the top bar", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.other.id)
      view = open(ctx.conn, "?tab=general")
      assert has_element?(view, ~s(#scope-picker[data-value="#{ctx.other.id}"]))
      refute has_element?(view, "#settings-each-site")

      view |> element("#settings-every-site") |> render_click()
      assert_patch(view, @path <> "?tab=general&site=global")
      settle(view)
      assert has_element?(view, row(ctx.site))
      assert has_element?(view, row(ctx.other))
    end

    test "gives way to a site picked in the top bar", ctx do
      view = open(ctx.conn, "?tab=general&site=#{ctx.site.id}")
      view |> element("[data-testid=site-switcher-site-#{ctx.other.id}]") |> render_click()
      assert_redirect(view, @path <> "?tab=general")
      assert has_element?(open(ctx.conn), ~s(#scope-picker[data-value="#{ctx.other.id}"]))
    end
  end

  describe "a site's admin" do
    setup ctx do
      {:ok, _} = Settings.put("site.tagline", "Mine", site_id: ctx.site.id)
      {:ok, _} = Settings.put("site.tagline", "Theirs", site_id: ctx.other.id)
      %{admin: admin_conn(ctx.site)}
    end

    test "has their own form and never the list", ctx do
      view = open(ctx.admin, "?tab=general")
      assert has_element?(view, "#settings-form")
      refute has_element?(view, "#settings-each-site")
      refute has_element?(view, "#settings-every-site")
      refute render(view) =~ "Theirs"
    end

    test "stays on their own site with another's id in the address", ctx do
      for asked <- [ctx.other.id, "global"] do
        view = open(ctx.admin, "?tab=general&site=#{asked}")
        refute has_element?(view, "#settings-each-site")
        refute render(view) =~ "Theirs"

        save(view, %{"site.tagline" => "Saved with #{asked}"})
        assert Settings.get_own("site.tagline", nil, ctx.site.id) == "Saved with #{asked}"
        assert Settings.get_own("site.tagline", nil, ctx.other.id) == "Theirs"
        assert Settings.get_own("site.tagline", "", nil) == ""
      end
    end

    test "changes nothing of another site by an event", ctx do
      view = open(ctx.admin, "?tab=general")
      render_click(view, "switch_scope", %{"scope" => ctx.other.id})
      render_click(view, "switch_scope", %{"scope" => "global"})
      render_click(view, "site_section", %{"section" => "general"})
      settle(view)
      refute has_element?(view, "#settings-each-site")

      render_click(view, "reset", %{"site" => ctx.other.id, "key" => "site.tagline"})
      assert Settings.get_own("site.tagline", nil, ctx.other.id) == "Theirs"
    end

    test "is refused another site's reset by the action itself", ctx do
      admin = create_admin("refused@example.com", ctx.site.id)

      assert {:error, _refused} =
               Runtime.master_reset_site_settings(ctx.other.id, ["site.tagline"], actor: admin)

      assert Settings.get_own("site.tagline", nil, ctx.other.id) == "Theirs"
    end
  end

  test "the master site's admin still can't change its email settings, and a master can", ctx do
    {:ok, _} = Settings.put("mailer.from", "site@example.com", site_id: ctx.site.id)
    view = open(admin_conn(ctx.site), "?tab=email")
    assert has_element?(view, "#mail-master-only")
    render_submit(view, "save", %{"settings" => %{"mailer.from" => "else@example.com"}})
    assert Settings.get_own("mailer.from", nil, ctx.site.id) == "site@example.com"

    view = open(ctx.conn, "?tab=email")
    press(view, element(view, "#settings-site-sections button", "Sender"))
    press(view, row(ctx.site, "-reset-mailer-from"))
    assert Settings.get_own("mailer.from", nil, ctx.site.id) == nil
  end

  test "a change made elsewhere reaches the rows, and a site gone leaves them", ctx do
    view = open(ctx.conn, "?tab=general")
    assert says(view, ctx.other, "site.tagline") == {"Empty", "default"}

    {:ok, _} =
      Runtime.master_put_site_settings(ctx.other.id, %{"site.tagline" => "Live"},
        actor: ctx.master
      )

    settle(view)
    assert says(view, ctx.other, "site.tagline") == {"Live", "own"}

    SiteState.delete(ctx.other.id)
    assert has_element?(open(ctx.conn, "?tab=general"), row(ctx.site))
    refute has_element?(open(ctx.conn, "?tab=general"), row(ctx.other))
  end

  # The repository's queries while `fun` runs, whichever process asks.
  defp queries(fun) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:mishka_cms_core, :repo, :query], &__MODULE__.query/4, self())
    fun.()
    :telemetry.detach(id)
    counted(0)
  end

  @doc false
  def query(_event, _measured, _meta, test), do: send(test, :query)

  defp counted(count) do
    receive do
      :query -> counted(count + 1)
    after
      0 -> count
    end
  end
end
