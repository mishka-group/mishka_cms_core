# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Test.SettingsLiveTest.SiteOnly do
  @moduledoc "A tab whose every setting is set for each site, registered by one test."
  def definitions do
    [
      MishkaCmsCore.Settings.define("probe.site_only", :string,
        default: "",
        category: "probe",
        scope: :site,
        label: "Probe"
      )
    ]
  end
end

defmodule MishkaCmsCoreWeb.Test.SettingsLiveTest do
  @moduledoc """
  Real LiveView tests for the settings admin page. A master admin sees the registry's tabs + a scope
  picker (Global + each site), switches tabs/scope, and saves — global writes land globally, a site
  scope writes a per-site override. A tenant admin is NOT redirected: they get the page locked to
  their own site, editing `:site`/`:both` settings while `:global` ones show read-only.
  """
  use MishkaCmsCore.ConnCase

  import Phoenix.LiveViewTest
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Test.Plugins.{
    CollapsedSettingsProvider,
    GatedSettingsProvider,
    ValidatedSettingsProvider
  }

  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}
  alias MishkaCmsCore.Runtime.{Media, SiteIcon}
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}
  alias MishkaCmsCore.Settings

  require Ash.Query

  @password "Password123!"
  @path "/admin/dashboard/settings"

  setup %{conn: conn} do
    SiteState.clear()
    :ok = Swoosh.TestAssertions.set_swoosh_global()
    Application.put_env(:ash_json_api, MishkaCmsCore.Accounts, router: MishkaCmsWeb.Router)

    site = create_site!(name: "localhost", host: "localhost", active: true, master: true)
    cache_site(site)
    :persistent_term.put(:mishka_installed, true)

    # The settings cache is process-global ETS, not sandboxed, so start each test from a clean one:
    # a sibling test's write outlives its rolled-back transaction and would read back as a real value.
    SettingsState.refresh()
    Settings.load_definitions()

    snapshot = SettingsState.snapshot()

    on_exit(fn ->
      :persistent_term.erase({Settings, :definitions})
      :persistent_term.erase(:mishka_installed)
      SettingsState.restore(snapshot)
    end)

    # `conn.host` feeds the LiveView socket/origin check; the raw `host` header is what SiteLookupPlug
    # reads (Plug forbids `put_req_header("host", …)`, so set it directly like the plug tests do).
    conn =
      conn
      |> Map.put(:host, "localhost")
      |> Map.update!(:req_headers, &[{"host", "localhost"} | List.keydelete(&1, "host", 0)])

    {:ok, conn: conn, site: site}
  end

  # The scope a master picks: open the header's picker, search the site's name, press its row.
  defp pick_scope(view, site_id) do
    view |> element("#scope-picker-button") |> render_click()
    render_async(view)

    view
    |> with_target("#scope-picker")
    |> render_change("search", %{
      "query" => MishkaCmsCore.Runtime.States.SiteState.get!(site_id).name
    })

    render_async(view)
    view |> element("#scope-picker-option-#{site_id}") |> render_click()
  end

  defp cache_site(site) do
    SiteState.save(%{
      id: site.id,
      name: site.name,
      host: site.host,
      priority: site.priority,
      active: site.active,
      master: site.master
    })
  end

  defp permission!(name) do
    case Permission |> Ash.Query.filter(name == ^name) |> Ash.read_one(authorize?: false) do
      {:ok, nil} ->
        Permission
        |> Ash.Changeset.for_create(:create, %{name: name}, authorize?: false)
        |> Ash.create!()

      {:ok, permission} ->
        permission
    end
  end

  defp create_admin(email, site_id, permission \\ "*") do
    attrs = %{email: email, password: @password, password_confirmation: @password}

    {:ok, user} =
      User
      |> Ash.Changeset.for_create(:register_with_password, attrs, authorize?: false)
      |> then(fn cs -> if site_id, do: Ash.Changeset.set_tenant(cs, site_id), else: cs end)
      |> Ash.create()

    UserPermission
    |> Ash.Changeset.for_create(:assign, %{}, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:user_id, user.id)
    |> Ash.Changeset.force_change_attribute(:permission_id, permission!(permission).id)
    |> Ash.create!(authorize?: false)

    user
  end

  # An admin an offline site lets through: the host's pipeline writes the viewer and the socket id on
  # every page load, and the page's own hook reads the one by the other.
  defp let_through(conn, email, site_id) do
    user = email |> create_admin(site_id) |> Ash.load!([:permissions], authorize?: false)
    MishkaCmsCore.Runtime.States.ViewerState.remember(user)
    on_exit(fn -> MishkaCmsCore.Runtime.States.ViewerState.forget(user.id) end)

    conn
    |> log_in(user, is_nil(site_id))
    |> Plug.Conn.put_session(
      :live_socket_id,
      MishkaCmsCore.Accounts.LiveSockets.live_socket_id(user)
    )
  end

  # Who is a master is read from the signed-in user's own token — issued with no site, on the master
  # site's address — so `master_mode` only stands for the choice the sign-in page would have kept, and
  # changes nothing once someone is signed in. A tenant admin's token names their own site.
  defp log_in(conn, user, master_mode \\ true) do
    conn
    |> Plug.Test.init_test_session(%{})
    |> Plug.Conn.put_session(:master_mode, master_mode)
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  # `has_element?/3` for text that carries the bidi isolates of a formatted message: the text of
  # each element matching `selector`, as LiveViewTest reads it, with the isolates taken out.
  defp has_text?(view, selector, text) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.any?(fn node ->
      node
      |> LazyHTML.text()
      |> String.replace(~r/[\s]+/, " ")
      |> String.trim()
      |> unmarked()
      |> Kernel.=~(text)
    end)
  end

  test "a master admin sees the settings page with the registry's category tabs", %{conn: conn} do
    conn = log_in(conn, create_admin("boss@example.com", nil))

    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#settings-tabs")
    assert has_element?(view, "#tab-general")
    assert has_element?(view, "#tab-notifications")
    assert has_element?(view, "#settings-save")
    # Master gets the scope picker (Global + each site), not a locked badge.
    assert has_element?(view, "#scope-picker")
    refute has_element?(view, "#scope-badge")
  end

  # A SETTING IS SHOWN TO WHOEVER MAY WRITE IT: a pages-only admin holds no setting area, so only
  # their own Preferences are theirs, and the site-wide tabs are not drawn.
  # The Pages entry of the sidebar is the page area's own, so its admin arranges that entry and no
  # other: the Sidebar tab holds the Pages switches alone, next to Preferences.
  test "an admin of the pages alone gets Preferences and the Pages entry of the Sidebar tab", %{
    conn: conn,
    site: site
  } do
    user = create_admin("pages@example.com", site.id, "admin:dashboard:runtime:page")
    conn = log_in(conn, user, false)

    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#tab-preferences")
    assert has_element?(view, "#tab-sidebar")
    refute has_element?(view, "#tab-general")
    refute has_element?(view, "#tab-notifications")
    refute has_element?(view, "#tab-security")

    {:ok, view, _html} = live(conn, @path <> "?tab=sidebar")

    assert has_element?(view, ~s(#settings-form [name="settings[sidebar.runtime.pages.visible]"]))

    refute has_element?(
             view,
             ~s(#settings-form [name="settings[sidebar.runtime.layouts.visible]"])
           )

    refute has_element?(view, ~s(#settings-form [name="settings[sidebar.account.users.visible]"]))
    refute has_element?(view, ~s(#settings-form [name="settings[sidebar.home.visible]"]))
  end

  test "an admin holding admin:dashboard:setting gets the site-wide tabs", %{
    conn: conn,
    site: site
  } do
    user = create_admin("settings@example.com", site.id, "admin:dashboard:setting")
    conn = log_in(conn, user, false)

    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#tab-general")
    assert has_element?(view, "#tab-preferences")
  end

  # A switched-off site's settings are still the master's to manage, so it stays in the picker.
  test "the scope picker lists a switched-off site too, marked as such", %{conn: conn} do
    off = create_site!(name: "dormant", host: "dormant.test", active: false)
    cache_site(off)
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    view |> element("#scope-picker-button") |> render_click()
    render_async(view)

    assert has_text?(view, "#scope-picker-option-#{off.id}", "dormant (inactive)")
  end

  # MORE SITES THAN A PAGE OF THE PICKER: Global stays on top, ten sites are drawn and Show more
  # draws the rest, a search narrows them and keeps Global out, and a pick switches the scope.
  test "the scope picker pages and searches the sites, Global first", %{conn: conn, site: site} do
    sites =
      for n <- 1..11 do
        filler = create_site!(name: "filler-#{n}", host: "filler-#{n}.test", active: true)
        cache_site(filler)
        filler
      end

    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    view |> element("#scope-picker-button") |> render_click()
    render_async(view)

    assert has_text?(view, "#scope-picker-pinned-global", "Global")
    assert has_element?(view, "#scope-picker-more")
    refute has_element?(view, "#scope-picker-option-#{site.id}")

    view |> element("#scope-picker-more") |> render_click()
    render_async(view)
    assert has_element?(view, "#scope-picker-option-#{site.id}")
    refute has_element?(view, "#scope-picker-more")

    # The box searches on each change of its text, pasted or filled in as well as typed: it belongs
    # to the picker's own form, drawn in a portal at the end of the body, whose phx-change searches.
    assert view |> element("#scope-picker-search") |> render() =~ ~s(form="scope-picker-detached")
    refute view |> element("#scope-picker-search") |> render() =~ "phx-keyup"

    portal = view |> element("#scope-picker-search-portal") |> render()
    assert portal =~ ~s(<form id="scope-picker-detached" phx-change="search" phx-submit="search")
    assert portal =~ ~s(phx-target=)
    assert view |> element("#scope-picker-search[name=query]") |> has_element?()

    view |> with_target("#scope-picker") |> render_change("search", %{"query" => "filler-11"})
    render_async(view)
    assert has_element?(view, "#scope-picker-option-#{List.last(sites).id}")
    refute has_element?(view, "#scope-picker-option-#{hd(sites).id}")
    refute has_element?(view, "#scope-picker-pinned-global")

    view |> element("#scope-picker-option-#{List.last(sites).id}") |> render_click()
    assert has_element?(view, "#scope-picker[data-value='#{List.last(sites).id}']")
    assert has_text?(view, "#scope-picker-label", "filler-11")

    view |> element("#scope-picker-button") |> render_click()
    render_async(view)
    view |> element("#scope-picker-pinned-global") |> render_click()
    assert has_element?(view, "#scope-picker[data-value='global']")
  end

  test "the scope picker's search box takes gervaz's keys: arrows, then Enter", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)
    view |> element("#scope-picker-button") |> render_click()
    render_async(view)

    # The hook moves through the options of the list the box names, by their ids, and picks one by
    # pressing it.
    hook = "#scope-picker[phx-hook='MishkaGervaz.UIAdapters.Tailwind.SearchSelect']"
    box = "input[role=combobox][data-free-text][aria-controls=scope-picker-list]"
    list = "#scope-picker-list[role=listbox][data-role=gervaz-relation-list]"

    assert has_element?(view, "#{hook} #{box}")
    assert has_element?(view, "#{hook} #{list} #scope-picker-pinned-global[role=option]")
    assert has_element?(view, "#{hook} #{list} #scope-picker-option-#{site.id}[role=option]")

    # A pick gives the focus back to the button.
    assert has_element?(
             view,
             ~s(#scope-picker-option-#{site.id}[phx-click*='["focus",{"to":"#scope-picker-button"}]'])
           )
  end

  test "switching tabs shows that category's settings", %{conn: conn} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    # General has cms.offline; Email in Global has the history's own.
    assert has_element?(view, "#set-cms-offline")
    refute has_element?(view, "#set-mailer-history_days")

    view |> element("#tab-email") |> render_click()

    assert has_element?(view, "#set-mailer-history_days")
    refute has_element?(view, "#set-cms-offline")
  end

  test "a tab with settings in Global keeps Save, and its unsaved dot takes no room", %{
    conn: conn
  } do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)
    assert has_element?(view, "#settings-save")
    refute has_element?(view, "#settings-per-site")
    refute has_element?(view, "#settings-dirty")

    view
    |> element("#settings-form")
    |> render_change(%{"settings" => %{"site.title" => "Typed"}})

    assert has_element?(view, "#settings-save > #settings-dirty.absolute.pointer-events-none")
  end

  test "saving a setting writes it through to the store", %{conn: conn} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    view
    |> form("#settings-form", settings: %{"site.title" => "Edited Title"})
    |> render_submit()

    assert Settings.get("site.title") == "Edited Title"
  end

  test "a master can switch to a site scope and save a per-site override", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    global_before = Settings.get("site.title")

    # Switch from Global to the site, then save a per-site title.
    pick_scope(view, site.id)

    view
    |> form("#settings-form", settings: %{"site.title" => "Per-Site Title"})
    |> render_submit()

    # The override lands on the site; the global value is untouched.
    assert Settings.get("site.title", nil, site.id) == "Per-Site Title"
    assert Settings.get("site.title") == global_before
  end

  describe "the site's time zone" do
    test "a master finds one by its city and saves it for the site alone", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#picked-site-time_zone", "Etc/UTC")
      pick_scope(view, site.id)
      pick_zone(view, "berlin", "Europe/Berlin")

      assert has_element?(view, "#picked-site-time_zone", "Europe/Berlin")
      assert Settings.get("site.time_zone", nil, site.id) == "Etc/UTC"

      view |> form("#settings-form") |> render_submit()

      assert Settings.get("site.time_zone", nil, site.id) == "Europe/Berlin"
      assert Settings.get("site.time_zone") == "Etc/UTC"
    end

    test "a site admin sets the one of their own site", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      pick_zone(view, "+09:00", "Asia/Tokyo")
      view |> form("#settings-form") |> render_submit()

      assert Settings.get("site.time_zone", nil, site.id) == "Asia/Tokyo"
      assert Settings.get("site.time_zone") == "Etc/UTC"
    end

    test "a forged one is not saved", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      render_submit(view, "save", %{"settings" => %{"site.time_zone" => "Mars/Olympus"}})

      assert has_element?(view, "#settings-form", "Choose a time zone from the list.")
      assert Settings.get("site.time_zone", nil, site.id) == "Etc/UTC"
    end

    test "is reset alone on a site, and what is typed in the other fields stays", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("site.time_zone", "Europe/Berlin", site_id: site.id)
      {:ok, _} = Settings.put("site.title", "Our Title", site_id: site.id)

      admin = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(admin, @path)

      refute has_element?(view, "#reset-site-tagline")
      view |> form("#settings-form", settings: %{"site.tagline" => "Typed"}) |> render_change()
      assert has_element?(view, "#reset-site-time_zone[data-confirm]", "Reset")
      view |> element("#reset-site-time_zone") |> render_click()

      assert Settings.get_own("site.time_zone", :none, site.id) == :none
      assert Settings.get_own("site.title", :none, site.id) == "Our Title"
      assert has_element?(view, "#picked-site-time_zone", "Etc/UTC")
      refute has_element?(view, "#reset-site-time_zone")
      assert has_element?(view, ~s(#set-site-tagline[value="Typed"]))
      assert has_element?(view, "#settings-dirty")
    end

    test "is reset in Global by a master, once it is saved", %{conn: conn} do
      {:ok, _} = Settings.put("site.time_zone", "Asia/Tokyo")
      master = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(master, @path)

      refute has_element?(view, "#reset-site-time_zone[data-confirm]")
      view |> element("#reset-site-time_zone") |> render_click()

      assert has_element?(view, "#picked-site-time_zone", "Etc/UTC")
      refute has_element?(view, "#reset-site-time_zone")
      assert Settings.get("site.time_zone") == "Asia/Tokyo"

      view |> form("#settings-form") |> render_submit()
      assert Settings.get("site.time_zone") == "Etc/UTC"
    end

    defp pick_zone(view, words, zone) do
      view |> element("#set-site-time_zone-button") |> render_click()
      render_async(view)
      view |> with_target("#set-site-time_zone") |> render_change("search", %{"query" => words})
      render_async(view)

      view
      |> element(~s(#set-site-time_zone [role="option"]), zone)
      |> render_click()
    end
  end

  describe "the site's logo, favicon and app icon" do
    test "a site's view offers Media Manager under each address; Global takes an address alone",
         %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=general")

      for key <- ~w(site-logo site-favicon site-app_icon) do
        assert has_element?(view, "#set-#{key}")
        refute has_element?(view, "#media-#{key}-library")
      end

      pick_scope(view, site.id)

      for key <- ~w(site-logo site-favicon site-app_icon) do
        assert has_element?(view, "#set-#{key}")
        assert has_element?(view, "#media-#{key}-library")
      end
    end

    test "a picture picked reaches the form as the field's own change, and is saved", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=general")
      pick_scope(view, site.id)
      logo = "/uploads/#{site.id}/media/brand/logo.svg"

      # What a pick in Media Manager pushes (`MediaField`'s `select`).
      render_hook(view, "validate", %{"settings" => %{"site.logo" => logo}})
      assert view |> element("#set-site-logo") |> render() =~ ~s(value="#{logo}")
      assert view |> element("#media-site-logo-preview img") |> render() =~ logo

      view |> form("#settings-form") |> render_submit()
      assert Settings.get("site.logo", nil, site.id) == logo

      # ✕ empties it the same way.
      view |> element("#media-site-logo-clear") |> render_click()
      view |> form("#settings-form") |> render_submit()
      assert Settings.get("site.logo", nil, site.id) == ""
    end

    test "an address that is neither a path nor a web address is not saved", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=general")
      pick_scope(view, site.id)

      view
      |> form("#settings-form", settings: %{"site.favicon" => "javascript:alert(1)"})
      |> render_submit()

      refute Settings.get("site.favicon", nil, site.id) == "javascript:alert(1)"
    end
  end

  # A LIST IS TYPED AS TEXT. Drawn as a list, HEEx joins it with spaces, and the save that followed
  # would split on commas and store one entry, `"en he"`, which is no language at all.
  test "a site's languages are shown comma-separated and saved as a list", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
    {:ok, view, _html} = live(conn, @path)

    pick_scope(view, site.id)

    assert has_element?(view, ~s(#set-site-languages[value="en, he"]))

    view
    |> form("#settings-form", settings: %{"site.languages" => "en, he, ar"})
    |> render_submit()

    assert Settings.get("site.languages", nil, site.id) == ["en", "he", "ar"]
    assert has_element?(view, ~s(#set-site-languages[value="en, he, ar"]))
  end

  # A LIST THAT IS NOT LANGUAGE CODES IS REFUSED WHERE IT IS TYPED. Stored, it would read back as
  # English alone, and every `:lang` page would stop answering the others without a word.
  test "a site's languages that are not language codes are not saved", %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
    {:ok, view, _html} = live(conn, @path)

    pick_scope(view, site.id)

    for typed <- ["English, Arabic", "en, xx", "en, en-u-nu-arab", ""] do
      view
      |> form("#settings-form", settings: %{"site.languages" => typed})
      |> render_submit()

      assert has_element?(view, "#flash-error")
      assert Settings.get("site.languages", nil, site.id) == ["en", "he"]
    end
  end

  test "a :master setting is editable in Global but hidden entirely in a site scope",
       %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    # Global view: the master-only list of languages sites may publish is editable.
    assert has_element?(view, "#set-site-allowed_languages")
    refute has_element?(view, "#set-site-allowed_languages[disabled]")

    pick_scope(view, site.id)

    # Site view: a :master setting disappears completely (not even read-only); a :both stays editable.
    refute has_element?(view, "#set-site-allowed_languages")
    assert has_element?(view, "#set-site-title")
  end

  # A MASTER BOUNDS EVERY SITE'S LANGUAGES from Global, and nowhere else: the two lists are
  # `scope: :master`, so a site view — a master's or a tenant's — does not draw them at all.
  describe "the languages a master allows and requires" do
    test "are edited in Global, and hidden in a site view", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#set-site-allowed_languages")
      assert has_element?(view, "#set-site-required_languages")
      refute has_element?(view, "#set-site-allowed_languages[disabled]")

      pick_scope(view, site.id)

      refute has_element?(view, "#set-site-allowed_languages")
      refute has_element?(view, "#set-site-required_languages")
      assert has_element?(view, "#set-site-languages")
    end

    test "are never shown to a site admin", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      refute has_element?(view, "#set-site-allowed_languages")
      refute has_element?(view, "#set-site-required_languages")
      assert has_element?(view, "#set-site-languages")
    end

    test "are saved as lists, and may be left empty", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      view
      |> form("#settings-form",
        settings: %{"site.allowed_languages" => "en, he", "site.required_languages" => ""}
      )
      |> render_submit()

      assert Settings.get("site.allowed_languages", nil, nil) == ["en", "he"]
      assert Settings.get("site.required_languages", nil, nil) == []
    end

    test "then a master cannot save a site language outside the allowed ones", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("site.allowed_languages", ["en", "he"])
      {:ok, _} = Settings.put("site.languages", ["en"], site_id: site.id)
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)
      pick_scope(view, site.id)

      view
      |> form("#settings-form", settings: %{"site.languages" => "en, fr"})
      |> render_submit()

      assert has_element?(view, "#flash-error")
      assert Settings.get("site.languages", nil, site.id) == ["en"]

      view
      |> form("#settings-form", settings: %{"site.languages" => "en, he"})
      |> render_submit()

      assert Settings.get("site.languages", nil, site.id) == ["en", "he"]
    end

    test "are stored as canonical language tags", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      view
      |> form("#settings-form",
        settings: %{
          "site.allowed_languages" => "en, PT-br, zh-hant",
          "site.required_languages" => "iw"
        }
      )
      |> render_submit()

      assert Settings.get("site.allowed_languages", nil, nil) == ["en", "pt-BR", "zh-Hant"]
      assert Settings.get("site.required_languages", nil, nil) == ["he"]
    end

    test "and a site admin adds an allowed one in any case, stored as its tag", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("site.allowed_languages", ["en", "pt-BR"])
      {:ok, _} = Settings.put("site.languages", ["en"], site_id: site.id)
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      view
      |> form("#settings-form", settings: %{"site.languages" => "en, PT-BR"})
      |> render_submit()

      assert Settings.get("site.languages", nil, site.id) == ["en", "pt-BR"]
      assert has_element?(view, ~s(#set-site-languages[value="en, pt-BR"]))
    end

    test "nor can a site admin, on their own site", %{conn: conn, site: site} do
      {:ok, _} = Settings.put("site.allowed_languages", ["en", "he"])
      {:ok, _} = Settings.put("site.languages", ["en"], site_id: site.id)
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      view
      |> form("#settings-form", settings: %{"site.languages" => "en, fr"})
      |> render_submit()

      assert has_element?(view, "#flash-error")
      assert Settings.get("site.languages", nil, site.id) == ["en"]
    end
  end

  # The offline switch reaches both views on purpose: a master throws it in Global to cover every
  # site, or on one site to cover that site; a tenant throws their own. `MishkaCmsCore.Settings`
  # `offline?/1` is what stops a site undoing the master's.
  test "the offline switch is editable in Global and in a site scope alike",
       %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#set-cms-offline")
    refute has_element?(view, "#set-cms-offline[disabled]")

    pick_scope(view, site.id)

    assert has_element?(view, "#set-cms-offline")
    refute has_element?(view, "#set-cms-offline[disabled]")
  end

  test "a tenant admin sees the page locked to their own site (no Global picker)", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)

    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#settings")
    assert has_element?(view, "#scope-badge")
    refute has_element?(view, "#scope-picker")
    # A tenant edits :site/:both settings; :master settings (whole-CMS) are hidden entirely.
    assert has_element?(view, "#set-site-title")
    refute has_element?(view, "#set-site-allowed_languages")
  end

  # The built-in holding page reads the site's own words, so the site writes them.
  test "and words its own holding page, leaving the global message alone", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
    {:ok, view, _html} = live(conn, @path)
    global_before = Settings.get("cms.maintenance_message")

    assert has_element?(view, "#set-cms-maintenance_message")
    refute has_element?(view, "#set-cms-maintenance_message[disabled]")

    view
    |> form("#settings-form", settings: %{"cms.maintenance_message" => "Back on Monday"})
    |> render_submit()

    assert Settings.get("cms.maintenance_message", nil, site.id) == "Back on Monday"
    assert Settings.get("cms.maintenance_message") == global_before
  end

  # Global and a site's own switch are OR-ed. A site view showing the global value offered a switch
  # that, turned off and saved, left the site offline and said "Settings saved".
  describe "a site's offline switch while Global holds every site offline" do
    setup do
      {:ok, _} = Settings.put("cms.offline", true)
      :ok
    end

    test "shows the site's own switch, and says Global holds it", %{conn: conn, site: site} do
      conn = let_through(conn, "tenant.admin@example.com", site.id)
      {:ok, view, _html} = live(conn, @path)

      refute has_element?(view, "#set-cms-offline[checked]")
      assert has_element?(view, "#held-cms-offline")
    end

    test "and a master sees the same in a site's view, not in Global", %{conn: conn, site: site} do
      conn = let_through(conn, "boss@example.com", nil)
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#set-cms-offline[checked]")
      refute has_element?(view, "#held-cms-offline")

      pick_scope(view, site.id)

      refute has_element?(view, "#set-cms-offline[checked]")
      assert has_element?(view, "#held-cms-offline")
    end

    test "a site that took itself offline shows its own switch on", %{conn: conn, site: site} do
      {:ok, _} = Settings.put("cms.offline", true, site_id: site.id)
      conn = let_through(conn, "tenant.admin@example.com", site.id)
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#set-cms-offline[checked]")
    end
  end

  test "no hold is shown while Global is off", %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
    {:ok, view, _html} = live(conn, @path)

    refute has_element?(view, "#held-cms-offline")
  end

  test "the Global view names the switch for what it does there", %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    assert view |> element("#settings-form") |> render() =~ "Take every site offline"

    pick_scope(view, site.id)

    html = view |> element("#settings-form") |> render()
    assert html =~ "Take this site offline"
    refute html =~ "Take every site offline"
  end

  test "and can take its own site offline from that page", %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#set-cms-offline")
    refute has_element?(view, "#set-cms-offline[disabled]")

    on_exit(fn -> MishkaCmsCore.Runtime.States.SettingsState.delete(site.id, "cms.offline") end)

    view
    |> form("#settings-form", settings: %{"cms.offline" => "true"})
    |> render_submit()

    assert Settings.offline?(site.id)
    refute Settings.offline?(nil)
  end

  test "a tenant cannot escalate to a global write via a forged switch_scope event", %{
    conn: conn,
    site: site
  } do
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
    {:ok, view, _html} = live(conn, @path)

    global_before = Settings.get("site.title")

    # Forge the master-only event over the socket, then save a :both setting.
    render_hook(view, "switch_scope", %{"scope" => "global"})

    view
    |> form("#settings-form", settings: %{"site.title" => "Hacked Global"})
    |> render_submit()

    # The write landed on the tenant's OWN site, never the global value.
    assert Settings.get("site.title") == global_before
    assert Settings.get("site.title", nil, site.id) == "Hacked Global"
  end

  test "a tenant cannot write a NEIGHBOUR's site via a forged switch_scope event", %{
    conn: conn,
    site: site
  } do
    neighbour = create_site!(name: "neighbour", host: "neighbour.test")
    conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
    {:ok, view, _html} = live(conn, @path)

    render_hook(view, "switch_scope", %{"scope" => neighbour.id})

    view
    |> form("#settings-form", settings: %{"site.title" => "Hacked Neighbour"})
    |> render_submit()

    assert Settings.get("site.title", :unset, neighbour.id) != "Hacked Neighbour"
    assert Settings.get("site.title", nil, site.id) == "Hacked Neighbour"
  end

  # Belt and braces: the page clamps a tenant to their own site, but that clamp is a convenience.
  # Even reaching past the page straight into the heçade, the resource's policies refuse.
  test "the resource refuses a tenant's cross-site write even with the page out of the way", %{
    site: site
  } do
    neighbour = create_site!(name: "neighbour", host: "neighbour.test")
    tenant = create_admin("tenant.admin@example.com", site.id)

    assert {:error, _} =
             Settings.put_as(tenant, "site.title", "Hacked", site_id: neighbour.id)

    assert Settings.get("site.title", :unset, neighbour.id) != "Hacked"
  end

  describe "attention dot" do
    test "flags the tab whose setting still holds a placeholder default, and clears once set", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))

      # `mailer.from` ships empty (attention_on_default: true) and lives under
      # Email on a site, so that tab is flagged there while nobody has set a real address.
      {:ok, view, _html} = live(conn, @path)
      refute has_element?(view, "#tab-email span.bg-\\[\\#e5484d\\]")
      pick_scope(view, site.id)

      assert has_element?(view, "#tab-email span.bg-\\[\\#e5484d\\]")
      refute has_element?(view, "#tab-general span.bg-\\[\\#e5484d\\]")

      view |> element("#tab-email") |> render_click()

      view
      |> form("#settings-form", settings: %{"mailer.from" => "hello@mishka.tools"})
      |> render_submit()

      refute has_element?(view, "#tab-email span.bg-\\[\\#e5484d\\]")
    end

    test "a setting without attention_on_default never flags its tab", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      # site.title is also at its default, but it is not a placeholder — General stays unflagged.
      assert Settings.get("site.title") == "MishkaCMS"
      refute has_element?(view, "#tab-general span.bg-\\[\\#e5484d\\]")
    end
  end

  test "each rendered field shows its definition's description", %{conn: conn, site: site} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    assert render(view) =~ "Show a holding page to visitors while you make changes."

    view |> element("#tab-notifications") |> render_click()

    assert render(view) =~ "Sends an email to all administrators on any grant or revoke."

    pick_scope(view, site.id)
    view |> element("#tab-email") |> render_click()

    assert render(view) =~ "Every email this site sends comes from this address"
  end

  describe "realtime reach" do
    test "a master's open page picks up a global write made elsewhere", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#set-site-title[value='MishkaCMS']")

      # Nobody touches the view: the resource publishes "setting:updated" and the page re-reads.
      Settings.put("site.title", "Changed Elsewhere")

      assert has_element?(view, "#set-site-title[value='Changed Elsewhere']")
    end

    test "a master watching Global also sees a site's write land", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      Settings.put("site.title", "Site Write", site_id: site.id)

      # The master's Global view is unchanged in VALUE (that write was the site's), but the page
      # refreshed rather than ignoring the broadcast — the global value still reads through.
      assert has_element?(view, "#set-site-title[value='MishkaCMS']")
      assert Settings.get("site.title", nil, site.id) == "Site Write"
    end

    test "a tenant refreshes for its own site and for global, but ignores another site", %{
      conn: conn,
      site: site
    } do
      other = create_site!(name: "other", host: "other.test", active: true)
      cache_site(other)

      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path)

      # Another site's write is out of this tenant's reach — the page must not re-read for it.
      Settings.put("site.title", "Other Site Title", site_id: other.id)
      assert has_element?(view, "#set-site-title[value='MishkaCMS']")

      # Their own site's write does reach them.
      Settings.put("site.title", "My Site Title", site_id: site.id)
      assert has_element?(view, "#set-site-title[value='My Site Title']")
    end
  end

  describe "a definition's own rules are enforced, not just displayed" do
    setup do
      Application.put_env(:mishka_cms_core, :settings_providers, [ValidatedSettingsProvider])
      Settings.load_definitions()
      on_exit(fn -> Application.put_env(:mishka_cms_core, :settings_providers, []) end)
      :ok
    end

    defp security_tab(conn) do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)
      view |> element("#tab-security") |> render_click()
      view
    end

    test "a locked setting renders read-only and cannot be written by posting its key", %{
      conn: conn
    } do
      view = security_tab(conn)

      # The input renders disabled, which is why `form/3` cannot even fill it — that is the UI half.
      assert has_element?(view, "#set-locked-fingerprint[disabled]")

      # The half that matters: posting the key anyway, as anything not a browser would, still writes
      # nothing. `render_submit/2` on the element sends params the rendered form never offered.
      view
      |> element("#settings-form")
      |> render_submit(%{"settings" => %{"locked.fingerprint" => "tampered"}})

      assert Settings.get("locked.fingerprint") == "do-not-touch"
    end

    test "an integer outside the bounds its definition declared is refused, and said so", %{
      conn: conn
    } do
      view = security_tab(conn)

      for typed <- ["500", "0", "-5"] do
        html =
          view
          |> element("#settings-form")
          |> render_submit(%{"settings" => %{"bounded.retention_days" => typed}})

        assert html =~ "could not be saved"
        assert has_element?(view, "[data-role=field-error]")
        assert Settings.get("bounded.retention_days") == 30
      end

      view
      |> element("#settings-form")
      |> render_submit(%{"settings" => %{"bounded.retention_days" => "90"}})

      assert Settings.get("bounded.retention_days") == 90
    end

    test "an integer outside the bounds shows its error as it is typed, and loses it once in them",
         %{conn: conn} do
      view = security_tab(conn)

      view
      |> element("#settings-form")
      |> render_change(%{"settings" => %{"bounded.retention_days" => "500"}})

      assert has_element?(view, "[data-role=field-error]")
      assert Settings.get("bounded.retention_days") == 30

      view
      |> element("#settings-form")
      |> render_change(%{"settings" => %{"bounded.retention_days" => "90"}})

      refute has_element?(view, "[data-role=field-error]")
    end

    test "a number that will not parse is refused instead of being written as zero", %{conn: conn} do
      view = security_tab(conn)

      html =
        view
        |> element("#settings-form")
        |> render_submit(%{"settings" => %{"bounded.retention_days" => "soon"}})

      assert html =~ "could not be saved"
      assert Settings.get("bounded.retention_days") == 30
    end

    test "a select value that is not on its list is refused", %{conn: conn} do
      view = security_tab(conn)

      html =
        view
        |> element("#settings-form")
        |> render_submit(%{"settings" => %{"choice.level" => "paranoid"}})

      assert html =~ "could not be saved"
      assert Settings.get("choice.level") == "standard"

      view
      |> form("#settings-form", settings: %{"choice.level" => "strict"})
      |> render_submit()

      assert Settings.get("choice.level") == "strict"
    end

    # The save loop walks every editable field on the tab, so a form that posts one input used to
    # blank out its neighbours. Only what the browser actually sent may be written.
    test "a field the form did not send is left alone", %{conn: conn} do
      view = security_tab(conn)

      view
      |> form("#settings-form", settings: %{"choice.level" => "strict"})
      |> render_submit()

      view
      |> form("#settings-form", settings: %{"bounded.retention_days" => "45"})
      |> render_submit()

      assert Settings.get("choice.level") == "strict"
      assert Settings.get("bounded.retention_days") == 45
    end
  end

  describe "permission-gated settings" do
    setup do
      Application.put_env(:mishka_cms_core, :settings_providers, [GatedSettingsProvider])
      Settings.load_definitions()
      on_exit(fn -> Application.put_env(:mishka_cms_core, :settings_providers, []) end)
      :ok
    end

    test "a user holding the permission sees the setting and its tab", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "#tab-deploy")

      view |> element("#tab-deploy") |> render_click()

      assert has_element?(view, "#set-secret-token")
    end

    test "a full dashboard admin holds it too, and sees it", %{conn: conn} do
      user = create_admin("full@example.com", nil, "admin:dashboard:*")
      conn = log_in(conn, user)

      {:ok, view, _html} = live(conn, @path <> "?tab=deploy")

      assert has_element?(view, "#set-secret-token")
    end

    test "the setting area alone does not show it, whose leaf does not cover the setting's own name" do
      secret = Settings.definition("secret.token")
      setting_area = create_admin("narrow@example.com", nil, "admin:dashboard:setting")
      setting_area = Ash.load!(setting_area, [:permissions], authorize?: false)

      refute Settings.writable?(secret, setting_area)
      assert Settings.writable?(Settings.definition("site.title"), setting_area)
    end

    test "a full dashboard admin sees neither a setting it may not write nor its tab", %{
      conn: conn
    } do
      conn = log_in(conn, create_admin("dashboard@example.com", nil, "admin:dashboard:*"))
      {:ok, view, _html} = live(conn, @path)

      refute has_element?(view, "#tab-vault")
      refute has_element?(view, "#set-vault-key")

      # Asked for by URL, the tab falls back to the first one this admin may see.
      {:ok, view, _html} = live(conn, @path <> "?tab=vault")

      refute has_element?(view, "#set-vault-key")
      assert has_element?(view, "#set-site-title")
    end

    test "a holder of the setting's own permission sees it on its tab", %{conn: conn} do
      conn = log_in(conn, create_admin("vault@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=vault")

      assert has_element?(view, "#tab-vault")
      assert has_element?(view, "#set-vault-key")
    end
  end

  test "a realtime broadcast does not clobber an in-progress edit", %{conn: conn} do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path)

    # The user is mid-edit (phx-change fired) but has not saved.
    view |> form("#settings-form", settings: %{"site.title" => "Typing…"}) |> render_change()

    # A setting change broadcasts to the shared topic — it must NOT reset the dirty form.
    send(view.pid, %Phoenix.Socket.Broadcast{
      topic: "setting:updated",
      event: "updated",
      payload: %{}
    })

    render(view)

    assert has_element?(view, "#set-site-title[value='Typing…']")
  end

  # How often anyone may sign in, ask for a reset or a sign-in link, or try their password to change
  # it is the whole CMS's to set, so only a master sees the limits — on a Security tab a site admin
  # does not get at all.
  describe "the sign-in limits" do
    @sign_in_limits [
      sign_in_per_account: 10,
      sign_in_per_ip: 30,
      reset_request_per_account: 3,
      reset_request_per_ip: 10,
      magic_link_per_account: 3,
      magic_link_per_ip: 10,
      change_password_per_account: 10
    ]

    test "are a master's to edit, on the Security tab, set to what the actions are written with",
         %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      assert has_element?(view, "#tab-security")

      for {key, default} <- @sign_in_limits do
        assert has_element?(view, "#set-security-#{key}[type='number'][value='#{default}']")
        refute has_element?(view, "#set-security-#{key}[disabled]")
      end
    end

    test "are not a site admin's, who sees only the site's own switches on the tab", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      assert has_element?(view, "#tab-security")
      assert has_element?(view, "#set-auth-sign_in-closed")
      assert has_element?(view, "#set-auth-sign_in-sign_out")

      for {key, _default} <- @sign_in_limits,
          do: refute(has_element?(view, "#set-security-#{key}"))
    end

    test "a limit a master saves holds from the next sign-in on", %{conn: conn, site: site} do
      previous = Application.fetch_env(:mishka_cms_core, MishkaCmsCore.Accounts.AuthRateLimit)
      Application.delete_env(:mishka_cms_core, MishkaCmsCore.Accounts.AuthRateLimit)

      on_exit(fn ->
        with {:ok, env} <- previous,
             do: Application.put_env(:mishka_cms_core, MishkaCmsCore.Accounts.AuthRateLimit, env)
      end)

      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      view
      |> form("#settings-form", settings: %{"security.sign_in_per_account" => "1"})
      |> render_submit()

      assert Settings.get("security.sign_in_per_account") == 1

      email = "limited-#{System.unique_integer([:positive])}@example.com"

      sign_in = fn ->
        User
        |> Ash.Query.for_read(
          :sign_in_with_password,
          %{email: email, password: "not-the-password"},
          tenant: site.id,
          context: %{ash_authentication_request: %{remote_ip: "192.0.2.10"}}
        )
        |> Ash.read_one()
      end

      assert {:error,
              %Ash.Error.Forbidden{errors: [%AshAuthentication.Errors.AuthenticationFailed{}]}} =
               sign_in.()

      assert {:error, %Ash.Error.Forbidden{errors: [%AshRateLimiter.LimitExceeded{}]}} =
               sign_in.()
    end
  end

  # What a search engine reads of a site: its robots.txt rules, which Global may set for every site,
  # and the extra addresses its sitemap lists, which are the site's alone.
  describe "the SEO tab" do
    test "holds the robots rules in Global, and both fields in a site's view", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=seo")

      assert has_text?(view, "#tab-seo", "SEO")
      assert has_element?(view, "textarea#set-seo-robots-extra")
      refute has_element?(view, "#set-seo-sitemap-paths")

      pick_scope(view, site.id)

      assert has_element?(view, "textarea#set-seo-robots-extra")
      assert has_element?(view, "#set-seo-sitemap-paths")
    end

    test "saves a site's extra sitemap addresses as a list", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path <> "?tab=seo")

      view
      |> form("#settings-form", settings: %{"seo.sitemap.paths" => "/pricing, /search?q=a"})
      |> render_submit()

      assert Settings.get("seo.sitemap.paths", nil, site.id) == ["/pricing", "/search?q=a"]
      assert has_element?(view, ~s(#set-seo-sitemap-paths[value="/pricing, /search?q=a"]))
    end

    # AN ADDRESS WITH A CAPTURE IS A PATTERN, which the sitemap would hand a crawler as written; one
    # with a space is not a URL.
    test "refuses an address that is not one path on the site", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, _} = Settings.put("seo.sitemap.paths", ["/pricing"], site_id: site.id)
      {:ok, view, _html} = live(conn, @path <> "?tab=seo")

      for typed <- ["/:lang/pricing", "/docs/*rest", "pricing", "/pricing, about", "/a b"] do
        view
        |> form("#settings-form", settings: %{"seo.sitemap.paths" => typed})
        |> render_submit()

        assert has_element?(view, "#flash-error"), "#{typed} was saved"
        assert Settings.get("seo.sitemap.paths", nil, site.id) == ["/pricing"]
      end
    end

    test "holds the share-card workers in Global alone, as a number from 0 to 4", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=seo")

      assert has_element?(
               view,
               ~s(input#set-share_cards-workers[type="number"][min="0"][max="4"][value="1"])
             )

      pick_scope(view, site.id)
      refute has_element?(view, "#set-share_cards-workers")
    end

    test "saves the share-card workers within 0..4, and refuses what is out of it or not a number",
         %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=seo")

      for {typed, saved} <- [{"3", 3}, {"9", 3}, {"-2", 3}, {"0", 0}, {"2", 2}] do
        view
        |> form("#settings-form", settings: %{"share_cards.workers" => typed})
        |> render_submit()

        assert Settings.get("share_cards.workers") == saved, "#{typed} saved as #{saved}"
      end

      html =
        view
        |> element("#settings-form")
        |> render_submit(%{"settings" => %{"share_cards.workers" => "two"}})

      assert html =~ "could not be saved"
      assert Settings.get("share_cards.workers") == 2
    end
  end

  describe "the Media tab's storage" do
    setup do
      MishkaCmsCore.Test.Plugins.MediaStore.start!()
      Settings.load_definitions()
      on_exit(&MishkaCmsCore.Test.Plugins.MediaStore.stop/0)
      :ok
    end

    test "a master picks a site's store on that site's view, and only there", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=media")
      refute has_element?(view, "#set-media-provider")
      assert has_element?(view, "#set-media-cache_seconds")
      assert has_element?(view, "#settings-each-site")
      assert has_element?(view, "#settings-save")

      pick_scope(view, site.id)
      refute has_element?(view, "#settings-each-site")
      assert has_element?(view, "#settings-save")
      assert has_element?(view, ~s(#set-media-provider option[value="local"]))
      assert has_element?(view, ~s(#set-media-provider option[value="memory"]))

      view |> form("#settings-form", settings: %{"media.provider" => "memory"}) |> render_submit()

      assert Settings.get_own("media.provider", nil, site.id) == "memory"
      assert {:ok, MishkaCmsCore.Test.Plugins.MediaStore} = Media.Provider.for_site(site.id)
    end

    test "a tab whose settings are all per site is the list of every site in the Global view", %{
      conn: conn,
      site: site
    } do
      providers = Application.get_env(:mishka_cms_core, :settings_providers, [])

      Application.put_env(
        :mishka_cms_core,
        :settings_providers,
        providers ++ [__MODULE__.SiteOnly]
      )

      Settings.load_definitions()

      on_exit(fn ->
        Application.put_env(:mishka_cms_core, :settings_providers, providers)
        Settings.load_definitions()
      end)

      conn = log_in(conn, create_admin("probe@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=probe")
      render_async(view)
      assert has_element?(view, "#settings-sites-site-#{site.id}", "Probe")
      refute has_element?(view, "#settings-form")
      refute has_element?(view, "#settings-save")

      pick_scope(view, site.id)
      refute has_element?(view, "#settings-each-site")
      assert has_element?(view, "#settings-save")
    end

    test "a master sets how long browsers keep files for every site, a site admin for theirs", %{
      conn: conn,
      site: site
    } do
      key = Media.CacheControl.setting_key()
      master = log_in(conn, create_admin("keeper@example.com", nil))
      {:ok, view, _html} = live(master, @path <> "?tab=media")
      view |> form("#settings-form", settings: %{key => "3600"}) |> render_submit()
      assert Settings.get_own(key, nil, nil) == 3600
      assert Media.CacheControl.header(site.id) == "public, max-age=3600"

      admin = log_in(conn, create_admin("own.keeper@example.com", site.id), false)
      {:ok, view, _html} = live(admin, @path <> "?tab=media")
      view |> form("#settings-form", settings: %{key => "60"}) |> render_submit()
      assert Settings.get_own(key, nil, site.id) == 60
      assert Settings.get_own(key, nil, nil) == 3600
      assert Media.CacheControl.header(site.id) == "public, max-age=60"
    end

    test "a site's blank cache time and its Reset use the Global value, and Reset keeps the store",
         %{conn: conn, site: site} do
      key = Media.CacheControl.setting_key()
      {:ok, _} = Settings.put(key, 3600)
      {:ok, _} = Settings.put("media.provider", "memory", site_id: site.id)

      admin = log_in(conn, create_admin("inherit.keeper@example.com", site.id), false)
      {:ok, view, _html} = live(admin, @path <> "?tab=media")
      view |> form("#settings-form", settings: %{key => "60"}) |> render_submit()
      assert Settings.get_own(key, nil, site.id) == 60
      refute has_element?(view, "#reset-media-provider")
      render_click(view, "reset_setting", %{"key" => "media.provider"})
      assert Settings.get_own("media.provider", nil, site.id) == "memory"

      view |> form("#settings-form", settings: %{key => ""}) |> render_submit()
      assert Settings.get_own(key, :none, site.id) == :none
      assert Media.CacheControl.header(site.id) == "public, max-age=3600"

      view |> form("#settings-form", settings: %{key => "60"}) |> render_submit()
      assert has_element?(view, "#settings-reset[data-confirm]")
      view |> element("#settings-reset") |> render_click()

      assert Settings.get_own(key, :none, site.id) == :none
      assert Settings.get_own("media.provider", nil, site.id) == "memory"
      assert Settings.get_own(key, nil, nil) == 3600
    end

    test "Reset refuses the store a site's files are read from, and a site with nothing set writes nothing",
         %{site: site} do
      admin = create_user_with_permissions!(["admin:dashboard:setting"], site_id: site.id)

      assert {:error, %Ash.Error.Invalid{errors: [refusal]}} =
               MishkaCmsCore.Runtime.reset_site_settings(["media.provider"],
                 actor: admin,
                 tenant: site.id
               )

      assert refusal.message == "is kept by Reset: change it on its own"

      assert {:ok, %{saved: [], unchanged: ["media.cache_seconds"]}} =
               MishkaCmsCore.Runtime.reset_site_settings(["media.cache_seconds"],
                 actor: admin,
                 tenant: site.id
               )
    end

    test "the first save after a refused value is typed is refused, and says so", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path <> "?tab=media")
      typed = %{"media.provider" => "not-a-store"}

      view |> element("#settings-form") |> render_change(%{"settings" => typed})
      assert has_element?(view, "#settings-save > #settings-dirty")

      html = view |> element("#settings-form") |> render_submit(%{"settings" => typed})

      assert html =~ "could not be saved"
      assert has_element?(view, "#error-media-provider")
      assert Settings.get_own("media.provider", nil, site.id) == nil
    end

    test "a site admin picks their own site's store", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path <> "?tab=media")
      assert has_element?(view, ~s(#set-media-provider option[value="memory"]))

      view |> form("#settings-form", settings: %{"media.provider" => "memory"}) |> render_submit()
      assert Settings.get_own("media.provider", nil, site.id) == "memory"
    end
  end

  describe "the Email tab" do
    @key "mailer.resend.api_key"

    test "offers the registered providers, each one's fields while it is the one chosen", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)
      # The history is a Gervaz table, which draws once its rows are read.
      _loaded = render_async(view)

      assert has_element?(view, ~s(#set-mailer-provider option[value="resend"]))
      assert has_element?(view, ~s(#set-mailer-provider option[value="none"]))
      refute has_element?(view, "#set-mailer-resend-api_key")

      choose!(view, "mailer.provider", "resend")
      assert has_element?(view, "#set-mailer-resend-api_key[type=password]")

      choose!(view, "mailer.provider", "none")
      refute has_element?(view, "#set-mailer-resend-api_key")

      assert has_element?(view, "#mail-test-form")
      assert has_element?(view, "#mail-deliveries")
    end

    test "a saved key is never drawn back, an empty save keeps it, and Remove clears it", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)
      choose!(view, "mailer.provider", "resend")

      view
      |> form("#settings-form", settings: %{@key => "re_secret_key_9z9z"})
      |> render_submit()

      assert Settings.secret(@key, site.id) == "re_secret_key_9z9z"

      html = render(view)
      refute html =~ "re_secret_key_9z9z"

      assert view |> element("#set-mailer-resend-api_key") |> render() |> unmarked() =~
               "ends in 9z9z"

      view |> form("#settings-form", settings: %{@key => ""}) |> render_submit()
      assert Settings.secret(@key, site.id) == "re_secret_key_9z9z"

      remove = element(view, "#clear-mailer-resend-api_key")
      assert remove |> render() |> unmarked() =~ ~r/data-confirm="Remove “[^”]+”\? What uses it/
      render_click(remove)
      assert Settings.secret(@key, site.id) == nil
      refute has_element?(view, "#clear-mailer-resend-api_key")
    end

    test "a test email goes to the typed address and lands in the history", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)

      view
      |> form("#mail-test-form", %{"to" => "someone@example.org"})
      |> render_submit()

      assert_receive {:email, %Swoosh.Email{to: [{_name, "someone@example.org"}]}}
      assert unmarked(render(view)) =~ "Test email sent to someone@example.org."
    end

    test "Global has none: it says each site sends its own, and keeps the history", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")

      assert has_element?(view, "#mail-note", "with its own settings, listed below.")
      assert view |> element("#mail-note") |> render() |> unmarked() =~ "settings of localhost."

      for gone <- ~w(#set-mailer-provider #set-mailer-from #mail-test-form #mail-not-sending),
          do: refute(has_element?(view, gone))

      assert has_element?(view, "#set-mailer-history_days")
      assert has_element?(view, "#settings-save")
      assert has_element?(view, "#mail-deliveries")
    end

    test "a master site with none says why it can't send, and nothing of what Global still stores",
         %{conn: conn, site: site} do
      default = Application.get_env(:mishka_cms_core, :mail_default_provider)
      Application.put_env(:mishka_cms_core, :mail_default_provider, "none")
      on_exit(fn -> Application.put_env(:mishka_cms_core, :mail_default_provider, default) end)

      {:ok, _} = Settings.put("mailer.provider", "dev_mailbox", site_id: nil)
      {:ok, _} = Settings.put("mailer.from", "owner@global.test", site_id: nil)

      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      refute render(view) =~ "owner@global.test"
      refute has_element?(view, "#set-mailer-provider")

      pick_scope(view, site.id)

      assert has_element?(view, "#mail-not-sending[role=status]", "localhost")
      assert has_element?(view, "#mail-not-sending", "No email provider is chosen.")
      assert has_element?(view, "#mail-not-sending", "Masters get none either.")
      refute has_element?(view, "#mail-not-sending", "Global")
      refute has_element?(view, "#mail-note", "Global")
      refute render(view) =~ "owner@global.test"
      assert has_element?(view, ~s(#set-mailer-provider option[value="none"][selected]))
    end

    test "a master on the master site changes them, and reads that masters' emails use them", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("mailer.provider", "none", site_id: site.id)
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)

      assert has_element?(view, "#mail-note", "go out with these settings too")
      refute has_element?(view, "#mail-master-only")
      assert has_element?(view, "#mail-not-sending", "Masters get none either.")
      assert has_element?(view, "#tab-email .bg-\\[\\#e5484d\\]")

      choose!(view, "mailer.provider", "dev_mailbox")
      view |> form("#settings-form") |> render_submit()
      refute has_element?(view, "#mail-not-sending")
      assert Settings.get_own("mailer.provider", nil, site.id) == "dev_mailbox"
    end

    test "the master site's admin reads why a master alone changes them, and finds nothing to press",
         %{conn: conn, site: site} do
      {:ok, _} = Settings.put("mailer.provider", "resend", site_id: site.id)
      {:ok, _} = Settings.put(@key, "re_secret_key_9z9z", site_id: site.id)
      conn = log_in(conn, create_admin("editor@example.com", site.id))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      html = render_async(view)

      assert has_element?(
               view,
               "#mail-master-only",
               "This site also sends the masters' sign-in emails, so only a master can change its email settings."
             )

      for field <- ~w(#set-mailer-provider #set-mailer-from #set-mailer-resend-api_key),
          do: assert(has_element?(view, field <> "[disabled]"))

      assert has_element?(view, "#set-mailer-resend-api_key[placeholder=Saved]")
      refute html =~ "9z9z"

      for gone <-
            ~w(#settings-save #settings-reset #mail-test-form #clear-mailer-resend-api_key #mail-note),
          do: refute(has_element?(view, gone))

      assert has_element?(view, "#mail-deliveries")

      render_submit(view, "save", %{"settings" => %{"mailer.provider" => "none"}})
      render_click(view, "reset", %{})
      render_click(view, "clear_secret", %{"key" => @key})
      render_submit(view, "send_test_email", %{"to" => "someone@example.org"})

      refute_received {:email, %Swoosh.Email{to: [{_name, "someone@example.org"}]}}
      assert Settings.get_own("mailer.provider", nil, site.id) == "resend"
      assert Settings.secret(@key, site.id) == "re_secret_key_9z9z"

      view |> element("#tab-general") |> render_click()
      assert has_element?(view, "#settings-save")
      refute has_element?(view, "#mail-master-only")
    end

    test "says at its top why another site can't send: no provider, or one without its key", %{
      conn: conn
    } do
      other = create_site!(name: "elsewhere", host: "elsewhere.test", active: true)
      cache_site(other)
      conn = log_in(conn, create_admin("boss@example.com", nil))

      for {provider, why} <- [
            {"none", "No email provider is chosen."},
            {"resend", "The email provider is missing its key or settings."}
          ] do
        {:ok, _} = Settings.put("mailer.provider", provider, site_id: other.id)
        {:ok, view, _html} = live(conn, @path <> "?tab=email")
        pick_scope(view, other.id)

        assert has_element?(view, "#mail-not-sending", why)
        assert has_element?(view, "#mail-not-sending", "The people of this site get no sign-in")
        refute has_element?(view, "#mail-not-sending", "Masters get none either.")
        refute has_element?(view, "#mail-note")

        view |> element("#tab-general") |> render_click()
        refute has_element?(view, "#mail-not-sending")
      end
    end

    test "a site that picked no provider is told so by the test email", %{conn: conn, site: site} do
      {:ok, _} = Settings.put("mailer.provider", "none", site_id: site.id)
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)

      view |> form("#mail-test-form", %{"to" => "someone@example.org"}) |> render_submit()

      assert render(view) =~ "No email provider is set for this site."
    end
  end

  describe "the Security tab's captcha" do
    test "is a site's: Global shows neither its fields nor its test", %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      refute has_element?(view, "#set-security-captcha-provider")
      refute has_element?(view, "#captcha-panel")
    end

    test "offers the registered providers, and only the chosen one's fields", %{
      conn: conn,
      site: site
    } do
      view = security_tab_of(conn, site)

      assert has_element?(view, ~s(#set-security-captcha-provider option[value="none"]))
      assert has_element?(view, ~s(#set-security-captcha-provider option[value="turnstile"]))
      assert has_element?(view, ~s(#set-security-captcha-provider option[value="recaptcha"]))
      refute has_element?(view, "#set-security-captcha-check_domain")
      refute has_element?(view, "#set-security-captcha-turnstile-site_key")
      refute has_element?(view, "#set-security-captcha-recaptcha-site_key")

      choose!(view, "security.captcha.provider", "turnstile")
      assert has_element?(view, "#set-security-captcha-check_domain")
      assert has_element?(view, "#set-security-captcha-turnstile-secret_key[type=password]")
      refute has_element?(view, "#set-security-captcha-recaptcha-site_key")

      choose!(view, "security.captcha.provider", "recaptcha")
      refute has_element?(view, "#set-security-captcha-turnstile-site_key")
      assert has_element?(view, "#set-security-captcha-recaptcha-version")
      refute has_element?(view, "#set-security-captcha-recaptcha-min_score")

      choose!(view, "security.captcha.recaptcha.version", "v3")
      assert has_element?(view, "#set-security-captcha-recaptcha-min_score")
    end

    test "a key saved under an older server key says so, flags the tab, and is typed again", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("security.captcha.provider", "turnstile", site_id: site.id)
      {:ok, _} = Settings.put("security.captcha.turnstile.site_key", "site-key", site_id: site.id)

      # What a key sealed under another SECRET_KEY_BASE looks like to this server: text it cannot open.
      SettingsState.put(site.id, "security.captcha.turnstile.secret_key", %{
        "value" => "sealed-under-an-older-key"
      })

      view = security_tab_of(conn, site)

      assert has_element?(view, "#unreadable-security-captcha-turnstile-secret_key")
      assert has_element?(view, "#tab-security span.bg-\\[\\#e5484d\\]")

      assert view |> element("#set-security-captcha-turnstile-secret_key") |> render() =~
               "Saved with an older server key"

      assert has_element?(view, "#clear-security-captcha-turnstile-secret_key")
      assert has_element?(view, "#captcha-test-none")

      view
      |> form("#settings-form",
        settings: %{
          "security.captcha.turnstile.secret_key" => "1x0000000000000000000000000000000AA"
        }
      )
      |> render_submit()

      refute has_element?(view, "#unreadable-security-captcha-turnstile-secret_key")
      refute has_element?(view, "#tab-security span.bg-\\[\\#e5484d\\]")

      assert view
             |> element("#set-security-captcha-turnstile-secret_key")
             |> render()
             |> unmarked() =~ "ends in 00AA"
    end

    test "a field not shown is not saved: the other provider's keys and switches stay", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("security.captcha.turnstile.site_key", "kept", site_id: site.id)
      view = security_tab_of(conn, site)

      choose!(view, "security.captcha.provider", "recaptcha")

      view
      |> form("#settings-form", settings: %{"security.captcha.recaptcha.site_key" => "google"})
      |> render_submit()

      assert Settings.get_own("security.captcha.provider", nil, site.id) == "recaptcha"
      assert Settings.get_own("security.captcha.recaptcha.site_key", nil, site.id) == "google"
      assert Settings.get_own("security.captcha.turnstile.site_key", nil, site.id) == "kept"

      choose!(view, "security.captcha.provider", "none")
      view |> form("#settings-form") |> render_submit()

      assert Settings.get_own("security.captcha.provider", nil, site.id) == "none"
      assert Settings.get_own("security.captcha.check_domain", true, site.id) == true
    end

    test "has nothing to test while the site asks none, and says why", %{conn: conn, site: site} do
      view = security_tab_of(conn, site)

      assert view |> element("#captcha-test-none") |> render() =~ "No captcha is chosen"
      assert has_element?(view, "#captcha-test-run[disabled]")
      refute has_element?(view, "#captcha-test-form [phx-hook=Captcha]")
    end

    test "draws the scope's saved captcha and says what the provider answered", %{
      conn: conn,
      site: site
    } do
      for {key, value} <- [
            {"security.captcha.provider", "turnstile"},
            {"security.captcha.turnstile.site_key", "1x00000000000000000000AA"},
            {"security.captcha.turnstile.secret_key", "1x0000000000000000000000000000000AA"}
          ] do
        {:ok, _} = Settings.put(key, value, site_id: site.id)
      end

      view = security_tab_of(conn, site)

      assert has_element?(view, "#captcha-test-form [phx-hook=Captcha][data-provider=turnstile]")

      Req.Test.allow(MishkaCmsCore.Captcha, self(), view.pid)
      Req.Test.stub(MishkaCmsCore.Captcha, &Req.Test.json(&1, %{"success" => true}))

      view
      |> form("#captcha-test-form")
      |> render_submit(%{captcha: %{captcha_token: "token-#{System.unique_integer()}"}})

      assert render(view) =~ "accepted the check"
      assert_push_event(view, "mishka:captcha:reset", %{})

      view |> form("#captcha-test-form") |> render_submit()
      assert render(view) =~ "Solve the check first"
    end
  end

  # The Security tab as a master sees it with `site` picked.
  defp security_tab_of(conn, site) do
    conn = log_in(conn, create_admin("boss@example.com", nil))
    {:ok, view, _html} = live(conn, @path <> "?tab=security")
    pick_scope(view, site.id)
    view
  end

  # What the select does in a browser: the form's change event, with the chosen value.
  defp choose!(view, key, value),
    do: view |> element("#settings-form") |> render_change(%{"settings" => %{key => value}})

  describe "the Security tab's sign-in methods" do
    setup do
      MishkaCmsCore.Test.SignInProviders.start()
      Settings.load_definitions()
      :ok
    end

    test "are one table of switches, the closed ways drawn on while open", %{
      conn: conn,
      site: site
    } do
      view = security_tab_of(conn, site)

      assert has_element?(view, ~s([data-role="settings-table"] #row-auth-password-closed))

      assert has_element?(
               view,
               ~s([data-role="settings-table"] #row-auth-providers-google-enabled)
             )

      assert has_element?(view, "#set-auth-password-closed[value=false][checked]")
      refute has_element?(view, "#set-auth-providers-google-enabled[checked]")
    end

    test "a provider switched on shows its keys at once, and they are saved", %{
      conn: conn,
      site: site
    } do
      view = security_tab_of(conn, site)

      refute has_element?(view, "#set-auth-providers-google-client_id")

      # As the browser sends a switch: text.
      choose!(view, "auth.providers.google.enabled", "true")
      assert has_element?(view, "#set-auth-providers-google-client_id")
      assert has_element?(view, "#set-auth-providers-google-client_secret[type=password]")

      # In Google's own row, under its description, and nowhere else.
      assert has_element?(
               view,
               "#row-auth-providers-google-enabled #set-auth-providers-google-client_id"
             )

      assert has_element?(
               view,
               "#row-auth-providers-google-enabled #set-auth-providers-google-client_secret"
             )

      refute has_element?(
               view,
               "#row-auth-providers-github-enabled [data-role=settings-row-fields]"
             )

      refute has_element?(view, "#row-auth-providers-google-client_id")

      view
      |> form("#settings-form",
        settings: %{
          "auth.providers.google.enabled" => "true",
          "auth.providers.google.client_id" => "an-id",
          "auth.providers.google.client_secret" => "a-secret"
        }
      )
      |> render_submit()

      assert Settings.get_own("auth.providers.google.enabled", false, site.id) == true
      assert Settings.get_own("auth.providers.google.client_id", nil, site.id) == "an-id"
      assert Settings.secret("auth.providers.google.client_secret", site.id) == "a-secret"
      assert MishkaCmsCore.Test.Plugins.SignInGoogle.ready?(site.id)
    end

    test "switching password off stores it closed", %{conn: conn, site: site} do
      view = security_tab_of(conn, site)

      # The switch off sends the hidden field, which says closed.
      view
      |> form("#settings-form", settings: %{"auth.password.closed" => "true"})
      |> render_submit()

      assert Settings.get_own("auth.password.closed", false, site.id) == true
      refute has_element?(view, "#set-auth-password-closed[checked]")
    end
  end

  describe "the Security tab of the master site" do
    @read_only ~w(#set-auth-providers-google-enabled #set-auth-providers-google-client_id
                  #set-auth-providers-google-client_secret #set-security-two_step
                  #set-security-captcha-provider #set-security-captcha-turnstile-site_key
                  #set-security-captcha-turnstile-secret_key)

    setup do
      MishkaCmsCore.Test.SignInProviders.start()
      Settings.load_definitions()
      :ok
    end

    defp sign_in_settings!(site) do
      for {key, value} <- [
            {"auth.providers.google.enabled", true},
            {"auth.providers.google.client_id", "an-id"},
            {"auth.providers.google.client_secret", "a-secret-7x7x"},
            {"security.captcha.provider", "turnstile"},
            {"security.captcha.turnstile.site_key", "a-site-key"},
            {"security.captcha.turnstile.secret_key", "a-secret-8y8y"}
          ],
          do: {:ok, _} = Settings.put(key, value, site_id: site.id)
    end

    test "its admin reads what only a master changes, why, and saves the rest", %{
      conn: conn,
      site: site
    } do
      sign_in_settings!(site)
      conn = log_in(conn, create_admin("editor@example.com", site.id))
      {:ok, view, html} = live(conn, @path <> "?tab=security")

      assert has_element?(
               view,
               "#security-master-only",
               "Masters sign in on this site too, so only a master can change its sign-in providers, its two-step sign-in and its captcha."
             )

      for field <- @read_only, do: assert(has_element?(view, field <> "[disabled]"), field)
      for hint <- ["7x7x", "8y8y"], do: refute(html =~ hint)

      assert has_element?(view, "#row-auth-providers-google-enabled", "Set by a master")
      assert has_element?(view, "label[for=set-security-two_step]", "Set by a master")
      assert has_element?(view, "label[for=set-security-captcha-provider]", "Set by a master")
      refute has_element?(view, "#row-auth-magic_link-closed", "Set by a master")

      for gone <-
            ~w(#clear-auth-providers-google-client_secret #clear-security-captcha-turnstile-secret_key #security-note),
          do: refute(has_element?(view, gone), gone)

      # A change elsewhere on the tab, as the browser sends it, leaves them as they are.
      view
      |> form("#settings-form", settings: %{"auth.allowed_emails" => "editor"})
      |> render_change()

      assert has_element?(view, "#set-auth-providers-google-enabled[checked]")
      assert has_element?(view, "#set-auth-providers-google-client_id[value=an-id]")

      # So does a save that is refused.
      view |> form("#settings-form") |> render_submit()
      assert has_element?(view, "#error-auth-allowed_emails")

      assert has_element?(
               view,
               ~s(#set-security-captcha-provider option[value="turnstile"][selected])
             )

      view
      |> form("#settings-form",
        settings: %{"auth.allowed_emails" => "", "auth.magic_link.closed" => "true"}
      )
      |> render_submit()

      assert Settings.get_own("auth.magic_link.closed", false, site.id) == true
      assert Settings.get_own("auth.providers.google.enabled", false, site.id) == true
      assert Settings.get_own("security.captcha.provider", nil, site.id) == "turnstile"
    end

    test "nothing its admin sends past the page changes them", %{conn: conn, site: site} do
      sign_in_settings!(site)
      conn = log_in(conn, create_admin("editor@example.com", site.id))
      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      render_submit(view, "save", %{
        "settings" => %{
          "auth.providers.google.enabled" => "false",
          "auth.providers.google.client_id" => "another-id",
          "security.captcha.provider" => "none",
          "security.two_step" => "off"
        }
      })

      render_click(view, "clear_secret", %{"key" => "auth.providers.google.client_secret"})
      render_click(view, "reset", %{})
      refute has_element?(view, "#reset-security-captcha-provider")
      render_click(view, "reset_setting", %{"key" => "security.captcha.provider"})
      render_click(view, "reset_setting", %{"key" => "no.such.setting"})

      assert Settings.get_own("auth.providers.google.enabled", false, site.id) == true
      assert Settings.get_own("auth.providers.google.client_id", nil, site.id) == "an-id"
      assert Settings.secret("auth.providers.google.client_secret", site.id) == "a-secret-7x7x"
      assert Settings.get_own("security.captcha.provider", nil, site.id) == "turnstile"
      assert Settings.get_own("security.two_step", nil, site.id) == nil
    end

    test "a master changes them there and reads that masters sign in with them", %{
      conn: conn,
      site: site
    } do
      view = security_tab_of(conn, site)

      assert has_element?(view, "#security-note", "Masters sign in with this site's providers")
      refute has_element?(view, "#security-master-only")
      refute render(view) =~ "Set by a master"

      view
      |> form("#settings-form", settings: %{"security.two_step" => "required"})
      |> render_submit()

      assert Settings.get_own("security.two_step", nil, site.id) == "required"
    end

    test "another site's admin changes their own, with no note", %{conn: conn} do
      other = create_site!(name: "elsewhere", host: "elsewhere.test", active: true)
      cache_site(other)

      conn =
        conn
        |> Map.put(:host, "elsewhere.test")
        |> Map.update!(
          :req_headers,
          &[{"host", "elsewhere.test"} | List.keydelete(&1, "host", 0)]
        )
        |> log_in(create_admin("editor@example.com", other.id))

      {:ok, view, _html} = live(conn, @path <> "?tab=security")

      for gone <- ~w(#security-note #security-master-only),
          do: refute(has_element?(view, gone), gone)

      choose!(view, "security.captcha.provider", "turnstile")

      view
      |> form("#settings-form",
        settings: %{
          "security.captcha.turnstile.site_key" => "their-key",
          "security.two_step" => "required"
        }
      )
      |> render_submit()

      assert Settings.get_own("security.captcha.provider", nil, other.id) == "turnstile"
      assert Settings.get_own("security.captcha.turnstile.site_key", nil, other.id) == "their-key"
      assert Settings.get_own("security.two_step", nil, other.id) == "required"
    end
  end

  describe "the scope badge" do
    defp badge(view, id),
      do:
        view
        |> element(~s(label[for="set-#{id}"] span))
        |> render()
        |> String.replace(~r/<[^>]*>/, "")
        |> String.trim()

    test "names the scope a save writes: the one in view, not the ones a setting allows", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=general")

      assert badge(view, "site-title") == "Global"

      view |> element("#tab-email") |> render_click()
      assert badge(view, "mailer-history_days") == "Global"

      pick_scope(view, site.id)
      assert badge(view, "mailer-provider") == "This site"

      view |> element("#tab-notifications") |> render_click()
      assert badge(view, "notify-retention_read_days") == "Global"
    end
  end

  defp closed_here?(site), do: Settings.get_own("auth.sign_in.closed", false, site.id) == true

  # Closing the way in behind yourself — signed out at once, or unable to sign in again — is refused
  # whole, judged on the tab as it will stand, so the same save that adds you to Still allowed passes.
  describe "a refused value says why under its field" do
    test "a master's bad from and reply-to show the address's own sentence", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=email")
      pick_scope(view, site.id)

      view
      |> form("#settings-form",
        settings: %{"mailer.from" => "noreply@xn--zz.localhost", "mailer.reply_to" => "info"}
      )
      |> render_submit()

      assert has_element?(view, "#flash-error")
      assert has_text?(view, "#error-mailer-from", "The part after xn-- is not valid Punycode.")
      assert has_text?(view, "#error-mailer-reply_to", "An email address needs an @.")
      refute has_text?(view, "#error-mailer-from", "This value is not accepted")
      assert Settings.get_own("mailer.from", nil, site.id) == nil
    end

    test "a site admin's bad allowed account names the address and says why", %{
      conn: conn,
      site: site
    } do
      editor = create_admin("editor@example.com", site.id, "admin:dashboard:*")
      {:ok, view, _html} = live(log_in(conn, editor, false), @path <> "?tab=security")

      view
      |> form("#settings-form",
        settings: %{"auth.allowed_emails" => "editor@example.com, a@xn--zz.com"}
      )
      |> render_submit()

      assert has_text?(view, "#error-auth-allowed_emails", "a@xn--zz.com")
      assert has_text?(view, "#error-auth-allowed_emails", "not valid Punycode.")
      assert Settings.get_own("auth.allowed_emails", [], site.id) == []
    end

    test "a value refused with no sentence keeps the general words", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=general")
      pick_scope(view, site.id)

      view
      |> form("#settings-form", settings: %{"site.theme_color" => "red"})
      |> render_submit()

      assert has_text?(view, "#error-site-theme_color", "This value is not accepted.")
    end
  end

  describe "an admin closing sign-in" do
    setup %{conn: conn, site: site} do
      editor = create_admin("editor@example.com", site.id, "admin:dashboard:*")
      {:ok, view, _html} = live(log_in(conn, editor, false), @path <> "?tab=security")
      %{view: view}
    end

    test "is refused when it would sign them out, and nothing is saved", %{view: view, site: site} do
      view
      |> form("#settings-form",
        settings: %{"auth.sign_in.closed" => "true", "auth.sign_in.sign_out" => "true"}
      )
      |> render_submit()

      assert has_text?(view, "#flash-error", "shut you out")
      refute closed_here?(site)
    end

    test "is refused when it would keep them from signing in again", %{view: view, site: site} do
      view
      |> form("#settings-form", settings: %{"auth.sign_in.closed" => "true"})
      |> render_submit()

      assert has_text?(view, "#flash-error", "shut you out")
      refute closed_here?(site)
    end

    test "is saved once the same save keeps them in", %{view: view, site: site} do
      view
      |> form("#settings-form",
        settings: %{
          "auth.sign_in.closed" => "true",
          "auth.sign_in.sign_out" => "true",
          "auth.allowed_emails" => "editor@example.com"
        }
      )
      |> render_submit()

      refute has_element?(view, "#flash-error")
      assert closed_here?(site)
    end

    test "is a master's to save freely", %{conn: conn, site: site} do
      {:ok, view, _html} =
        live(log_in(conn, create_admin("boss@example.com", nil)), @path <> "?tab=security")

      pick_scope(view, site.id)

      view
      |> form("#settings-form",
        settings: %{"auth.sign_in.closed" => "true", "auth.sign_in.sign_out" => "true"}
      )
      |> render_submit()

      refute has_element?(view, "#flash-error")
      assert closed_here?(site)
    end
  end

  # Where the ids stand in the page, in the order they are drawn: a test says the order it expects
  # and gets the order it found.
  defp in_page_order(view, ids) do
    html = render(view)

    Enum.sort_by(ids, fn id ->
      {at, _length} = :binary.match(html, ~s(id="#{id}"))
      at
    end)
  end

  # THE OPTIONAL APP SETTINGS SIT IN A CLOSED ACCORDION: Favicon and App icon for any view, the short
  # name and the colors for a site's. It is drawn closed whatever its fields hold, right under Site
  # logo, and opens by itself only for a value the last save refused. Its fields stay in the form
  # either way.
  describe "the App & home screen section" do
    @group "[data-role=settings-group]"
    @global "#settings-group-app-home-screen-global"
    @fields ~w(site.app_short_name site.theme_color site.background_color)
    @inside ~w(site-favicon site-app_icon site-app_short_name site-theme_color site-background_color)

    defp section(site), do: "#settings-group-app-home-screen-#{site.id}"

    defp site_view(conn, site) do
      {:ok, view, _html} = live(conn, @path <> "?tab=general")
      pick_scope(view, site.id)
      view
    end

    test "is a closed accordion holding Favicon, App icon, Short name and the two colors", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)

      assert has_text?(view, "#{section(site)}#{@group} > summary", "App & home screen")
      refute has_element?(view, "#{section(site)}[open]")

      # Closed, its fields are still in the form, so one typed after opening is submitted.
      for key <- @inside do
        assert has_element?(view, "#{section(site)} #set-#{key}")
      end

      ids = Enum.map(@inside, &"set-#{&1}")
      assert in_page_order(view, Enum.reverse(ids)) == ids

      assert render(element(view, section(site))) =~ "phx-mounted"
    end

    test "is in the Global view too, holding Favicon and App icon alone", %{conn: conn} do
      {:ok, view, _html} =
        conn |> log_in(create_admin("boss@example.com", nil)) |> live(@path <> "?tab=general")

      assert has_text?(view, "#{@global}#{@group} > summary", "App & home screen")
      refute has_element?(view, "#{@global}[open]")

      fields =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#{@global} [id^=set-]")
        |> Enum.flat_map(&LazyHTML.attribute(&1, "id"))

      assert fields == ["set-site-favicon", "set-site-app_icon"]

      for key <- ~w(site-app_short_name site-theme_color site-background_color) do
        refute has_element?(view, "#set-#{key}")
      end
    end

    test "stands right under Site logo and before the languages, in a site's view and Global's",
         %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("boss@example.com", nil))

      {:ok, global, _html} = live(conn, @path <> "?tab=general")

      expected = ~w(settings-ungrouped set-site-title set-site-logo
          settings-group-app-home-screen-global set-site-favicon set-site-app_icon
          settings-ungrouped-2 set-site-languages set-cms-offline)

      assert in_page_order(global, Enum.reverse(expected)) == expected
      assert has_element?(global, "#settings-ungrouped #set-site-logo")
      assert has_element?(global, "#settings-ungrouped-2 #set-site-languages")
      refute has_element?(global, "#settings-ungrouped-3")

      view = site_view(conn, site)

      expected = ~w(settings-ungrouped set-site-title set-site-logo
          settings-group-app-home-screen-#{site.id} set-site-favicon set-site-app_icon
          set-site-app_short_name set-site-theme_color set-site-background_color
          settings-ungrouped-2 set-site-languages set-cms-offline)

      assert in_page_order(view, Enum.reverse(expected)) == expected
      assert has_element?(view, "#settings-ungrouped #set-site-logo")
      refute has_element?(view, "#settings-ungrouped #set-site-favicon")
      assert has_element?(view, "#settings-ungrouped-2 #set-site-languages")
      refute has_element?(view, "#settings-ungrouped-3")
    end

    test "stays closed while its fields hold values, which are still in the fields", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))

      values = [
        {"site.favicon", "/uploads/brand/favicon.svg"},
        {"site.app_icon", "https://example.test/app-icon.png"},
        {"site.app_short_name", "Mishka"},
        {"site.theme_color", "#07070d"},
        {"site.background_color", "#fff"}
      ]

      for {key, value} <- values do
        for {other, _value} <- values, do: {:ok, _} = Settings.put(other, "", site_id: site.id)
        {:ok, _} = Settings.put(key, value, site_id: site.id)

        view = site_view(conn, site)
        refute has_element?(view, "#{section(site)}[open]"), key

        assert has_element?(
                 view,
                 ~s(#{section(site)} #set-#{String.replace(key, ".", "-")}[value="#{value}"])
               )
      end

      for {key, value} <- values, do: {:ok, _} = Settings.put(key, value, site_id: site.id)
      view = site_view(conn, site)
      refute has_element?(view, "#{section(site)}[open]")

      {:ok, _} = Settings.put("site.favicon", "/uploads/brand/global.svg")
      {:ok, global, _html} = live(conn, @path <> "?tab=general")
      refute has_element?(global, "#{@global}[open]")

      assert has_element?(
               global,
               ~s(#{@global} #set-site-favicon[value="/uploads/brand/global.svg"])
             )
    end

    test "is drawn closed for the site in view, each its own", %{conn: conn, site: site} do
      other = create_site!(name: "other.test", host: "other.test", active: true)
      cache_site(other)
      {:ok, _} = Settings.put("site.theme_color", "#07070d", site_id: site.id)

      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)
      assert has_element?(view, "#{section(site)}#{@group}")
      refute has_element?(view, "#{section(site)}[open]")

      pick_scope(view, other.id)
      assert has_element?(view, "#{section(other)}#{@group}")
      refute has_element?(view, "#{section(other)}[open]")
      refute has_element?(view, section(site))

      pick_scope(view, site.id)
      assert has_element?(view, "#{section(site)}#{@group}")
      refute has_element?(view, "#{section(site)}[open]")
      assert has_element?(view, ~s(#set-site-theme_color[value="#07070d"]))
    end

    test "saves a short name and two colors for the site in view, trimmed, and not for Global", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)

      view
      |> form("#settings-form",
        settings: %{
          "site.app_short_name" => "  Mishka ",
          "site.theme_color" => " #07070d ",
          "site.background_color" => "#ABC"
        }
      )
      |> render_submit()

      assert has_element?(view, "#flash-success")
      assert Settings.get("site.app_short_name", nil, site.id) == "Mishka"
      assert Settings.get("site.theme_color", nil, site.id) == "#07070d"
      assert Settings.get("site.background_color", nil, site.id) == "#ABC"
      assert Settings.get("site.theme_color") == nil

      refute has_element?(view, "#{section(site)}[open]")
      assert has_element?(view, ~s(#{section(site)} #set-site-theme_color[value="#07070d"]))
      refute has_element?(view, "#{section(site)} [data-role=field-error]")

      view
      |> form("#settings-form",
        settings: %{
          "site.app_short_name" => "",
          "site.theme_color" => "",
          "site.background_color" => ""
        }
      )
      |> render_submit()

      for key <- @fields, do: assert(Settings.get(key, nil, site.id) == "")
      refute has_element?(view, "#{section(site)}[open]")
    end

    test "saves a Favicon and an App icon, for the site in view and for Global", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      view = site_view(conn, site)

      view
      |> form("#settings-form",
        settings: %{
          "site.favicon" => "/uploads/brand/favicon.svg",
          "site.app_icon" => "https://example.test/app-icon.png"
        }
      )
      |> render_submit()

      assert has_element?(view, "#flash-success")
      assert Settings.get("site.favicon", nil, site.id) == "/uploads/brand/favicon.svg"
      assert Settings.get("site.app_icon", nil, site.id) == "https://example.test/app-icon.png"
      refute has_element?(view, "#{section(site)}[open]")

      {:ok, global, _html} = live(conn, @path <> "?tab=general")

      global
      |> form("#settings-form", settings: %{"site.favicon" => "/uploads/brand/global.svg"})
      |> render_submit()

      assert Settings.get("site.favicon") == "/uploads/brand/global.svg"
      refute has_element?(global, "#{@global}[open]")
    end

    test "refuses a color that is not #rgb or #rrggbb, says so under the field and opens", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)
      colors = ~w(site.theme_color site.background_color)

      # The form sends every field it holds, so the other color is sent empty each time.
      submit = fn key, value ->
        typed = Map.new(colors, &{&1, if(&1 == key, do: value, else: "")})
        view |> form("#settings-form", settings: typed) |> render_submit()
      end

      for key <- colors, refused <- ["red", "#12", "#1234567", "07070d"] do
        field = String.replace(key, ".", "-")
        submit.(key, refused)

        assert has_element?(view, "#flash-error"), "#{key} #{refused}"
        assert has_element?(view, "#error-#{field}[data-role=field-error]")
        assert has_element?(view, "#{section(site)}[open]")
        assert has_element?(view, ~s(#set-#{field}[value="#{refused}"]))
        assert Settings.get(key, nil, site.id) == nil
      end

      for key <- colors, accepted <- ["#abc", "#0b0a14"] do
        submit.(key, accepted)

        assert has_element?(view, "#flash-success"), "#{key} #{accepted}"
        refute has_element?(view, "#error-#{String.replace(key, ".", "-")}")
        refute has_element?(view, "#{section(site)}[open]")
        assert Settings.get(key, nil, site.id) == accepted
      end
    end

    test "refuses an address that is neither a path nor a web address and opens, in any view", %{
      conn: conn,
      site: site
    } do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      view = site_view(conn, site)

      for field <- ~w(site.favicon site.app_icon) do
        view
        |> form("#settings-form", settings: %{field => "javascript:alert(1)"})
        |> render_submit()

        key = String.replace(field, ".", "-")
        assert has_element?(view, "#error-#{key}[data-role=field-error]"), field
        assert has_element?(view, "#{section(site)}[open]"), field
        assert Settings.get(field, nil, site.id) in [nil, ""]

        view |> form("#settings-form", settings: %{field => ""}) |> render_submit()
        refute has_element?(view, "#error-#{key}"), field
        refute has_element?(view, "#{section(site)}[open]"), field
      end

      {:ok, global, _html} = live(conn, @path <> "?tab=general")

      global
      |> form("#settings-form", settings: %{"site.favicon" => "javascript:alert(1)"})
      |> render_submit()

      assert has_element?(global, "#error-site-favicon[data-role=field-error]")
      assert has_element?(global, "#{@global}[open]")
    end

    test "refuses a short name over 30 characters, and takes one of 30", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)
      thirty = String.duplicate("م", 30)

      view
      |> form("#settings-form", settings: %{"site.app_short_name" => thirty <> "م"})
      |> render_submit()

      assert has_element?(view, "#error-site-app_short_name")
      assert has_element?(view, "#{section(site)}[open]")
      assert Settings.get("site.app_short_name", nil, site.id) == nil

      view
      |> form("#settings-form", settings: %{"site.app_short_name" => thirty})
      |> render_submit()

      refute has_element?(view, "#error-site-app_short_name")
      refute has_element?(view, "#{section(site)}[open]")
      assert Settings.get("site.app_short_name", nil, site.id) == thirty
    end

    test "takes a refused value's message away when the field is edited again", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)

      view |> form("#settings-form", settings: %{"site.theme_color" => "red"}) |> render_submit()
      assert has_element?(view, "#error-site-theme_color")

      view |> form("#settings-form", settings: %{"site.theme_color" => "#ff"}) |> render_change()
      refute has_element?(view, "#error-site-theme_color")
    end

    test "says a refused value under any tab's field, not just this section's", %{
      conn: conn,
      site: site
    } do
      {:ok, _} = Settings.put("site.languages", ["en", "he"], site_id: site.id)
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)

      view
      |> form("#settings-form", settings: %{"site.languages" => "English"})
      |> render_submit()

      assert has_element?(view, "#error-site-languages[data-role=field-error]")
      refute has_element?(view, "#error-site-title")
      refute has_element?(view, "#{section(site)}[open]")
    end

    test "is the tenant admin's too, on their own site", %{conn: conn, site: site} do
      conn = log_in(conn, create_admin("tenant.admin@example.com", site.id), false)
      {:ok, view, _html} = live(conn, @path <> "?tab=general")

      assert has_element?(view, "#{section(site)}#{@group}")
      refute has_element?(view, "#{section(site)}[open]")

      view
      |> form("#settings-form", settings: %{"site.theme_color" => "#07070d"})
      |> render_submit()

      assert Settings.get("site.theme_color", nil, site.id) == "#07070d"
      refute has_element?(view, "#{section(site)}[open]")
      assert has_element?(view, ~s(#{section(site)} #set-site-theme_color[value="#07070d"]))
    end

    test "a saved color is what the site's pages and manifest say next, with no restart", %{
      conn: conn,
      site: site
    } do
      view = conn |> log_in(create_admin("boss@example.com", nil)) |> site_view(site)
      assert SiteIcon.theme_color(site.id) == nil

      view
      |> form("#settings-form",
        settings: %{"site.theme_color" => "#07070d", "site.app_short_name" => "Mishka"}
      )
      |> render_submit()

      assert SiteIcon.theme_color(site.id) == "#07070d"
      assert SiteIcon.short_name(site.id) == "Mishka"

      view |> form("#settings-form", settings: %{"site.theme_color" => ""}) |> render_submit()
      assert SiteIcon.theme_color(site.id) == nil
      assert SiteIcon.short_name(site.id) == "Mishka"
    end
  end

  # AN ACCORDION IS A GROUP'S, FOR ANY TAB: closed whatever its settings hold, opened by a refused
  # value alone. The tab's sections stand in the order its settings are declared.
  describe "a collapsed group of another tab" do
    setup do
      Application.put_env(:mishka_cms_core, :settings_providers, [CollapsedSettingsProvider])
      Settings.load_definitions()
      on_exit(fn -> Application.put_env(:mishka_cms_core, :settings_providers, []) end)
      :ok
    end

    defp tuning_view(conn) do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      {:ok, view, _html} = live(conn, @path <> "?tab=#{CollapsedSettingsProvider.category()}")
      view
    end

    test "is closed while every setting holds its default, even a default that is not empty", %{
      conn: conn
    } do
      view = tuning_view(conn)

      assert has_element?(view, "#settings-group-advanced-global[data-role=settings-group]")
      refute has_element?(view, "#settings-group-advanced-global[open]")
      assert has_element?(view, "#settings-group-advanced-global #set-tuning-limit[value=\"10\"]")
    end

    test "stays closed for a select, a switch, a number or a secret that is not at its default",
         %{conn: conn} do
      conn = log_in(conn, create_admin("boss@example.com", nil))
      path = @path <> "?tab=#{CollapsedSettingsProvider.category()}"

      for {key, value} <- [
            {"tuning.mode", "strict"},
            {"tuning.verbose", true},
            {"tuning.limit", 11},
            {"tuning.token", "abcd-1234"}
          ] do
        {:ok, _} = Settings.put(key, value)
        {:ok, view, _html} = live(conn, path)

        assert has_element?(view, "#settings-group-advanced-global[data-role=settings-group]"),
               key

        refute has_element?(view, "#settings-group-advanced-global[open]"), key

        default = Settings.definition(key).default
        {:ok, _} = Settings.put(key, default)
      end
    end

    test "stays closed once a save leaves one of its settings off its default", %{conn: conn} do
      view = tuning_view(conn)

      view
      |> form("#settings-form", settings: %{"tuning.mode" => "strict"})
      |> render_submit()

      assert Settings.get("tuning.mode") == "strict"
      refute has_element?(view, "#settings-group-advanced-global[open]")
    end

    test "opens for a value the save refused, and is drawn closed by the next save that passes",
         %{conn: conn} do
      view = tuning_view(conn)

      view |> form("#settings-form", settings: %{"tuning.limit" => "many"}) |> render_submit()

      assert has_element?(view, "#error-tuning-limit[data-role=field-error]")
      assert has_element?(view, "#settings-group-advanced-global[open]")
      assert Settings.get("tuning.limit") == 10

      view |> form("#settings-form", settings: %{"tuning.limit" => "12"}) |> render_submit()

      refute has_element?(view, "#error-tuning-limit")
      refute has_element?(view, "#settings-group-advanced-global[open]")
      assert Settings.get("tuning.limit") == 12
    end

    test "leaves a group that does not collapse a plain heading, and so a lone collapsed setting",
         %{conn: conn} do
      view = tuning_view(conn)

      assert has_element?(view, "#settings-group-plain-global[data-role=settings-section]")
      assert has_text?(view, "#settings-group-plain-global h3", "Plain")
      assert has_element?(view, "#settings-group-plain-global #set-tuning-label")
      refute has_element?(view, "#settings-group-plain-global[open]")

      assert has_element?(view, "#settings-ungrouped[data-role=settings-section]")
      assert has_element?(view, "#settings-ungrouped #set-tuning-alone")
      refute has_element?(view, "#settings-ungrouped h3")

      assert render(view) |> LazyHTML.from_fragment() |> LazyHTML.query("details") |> Enum.count() ==
               1
    end

    test "draws its sections in the order its settings are declared", %{conn: conn} do
      view = tuning_view(conn)

      # `tuning.depth` is declared after Plain, and joins the Advanced group where it first stands.
      assert has_element?(view, "#settings-group-advanced-global #set-tuning-depth")
      refute has_element?(view, "#settings-group-plain-global #set-tuning-depth")

      # The group between the two runs of ungrouped settings ends the first, and the next is numbered.
      assert has_element?(view, "#settings-ungrouped-2[data-role=settings-section]")
      assert has_element?(view, "#settings-ungrouped-2 #set-tuning-tail")
      refute has_element?(view, "#settings-ungrouped-2 h3")
      refute has_element?(view, "#settings-ungrouped-3")

      expected = ~w(settings-group-advanced-global set-tuning-mode set-tuning-token
          set-tuning-depth settings-group-plain-global set-tuning-label settings-ungrouped
          set-tuning-alone settings-group-last-global set-tuning-last settings-ungrouped-2
          set-tuning-tail)

      assert in_page_order(view, Enum.reverse(expected)) == expected
    end
  end

  describe "the players pages may embed" do
    test "the setting takes https origins and refuses anything else" do
      definition = Settings.definition("security.frame_origins")

      assert definition.category == "security"

      assert {:ok, ["https://www.youtube-nocookie.com", "https://player.vimeo.com"]} =
               Settings.cast(
                 definition,
                 "https://www.youtube-nocookie.com, https://player.vimeo.com"
               )

      assert :error = Settings.cast(definition, "https://ok.example.com, javascript:x")
      assert :error = Settings.cast(definition, "https://www.youtube.com/embed/x")
    end
  end
end
