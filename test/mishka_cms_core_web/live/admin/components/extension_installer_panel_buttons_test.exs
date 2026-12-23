# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanelButtonsTest do
  @moduledoc """
  The header's "Not set up" badge and its doctor button can be drawn a second time, such as in a
  phone's row when the header is hidden there: `button_id` names the second button, which still
  opens the one installer or the one doctor modal. The first screen says what setting the extension
  up adds, and only that.
  """
  # The installed mark is read through the settings cache, a process every test shares.
  use MishkaCmsCore.ConnCase, async: false

  import MishkaCmsCore.Test.Factory
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel

  # An extension's dashboard, set up as its `mount/3` does.
  defmodule Dashboard do
    @moduledoc false
    use Phoenix.LiveView

    @permissions [
      {"admin:dashboard:panel", "The panel."},
      {"admin:dashboard:panel:sell", "Sell."}
    ]

    @impl true
    def mount(_params, %{"site_id" => site_id, "ships" => ships, "bundle" => bundle}, socket) do
      new_socket =
        socket
        |> ExtensionInstallerPanel.setup(
          [app: :mishka_panel_buttons, noun: "panel"] ++ ships(ships, bundle)
        )
        |> ExtensionInstallerPanel.start_on(site_id)

      {:ok, new_socket}
    end

    defp ships("unsaid", _bundle), do: []
    defp ships("nothing", _bundle), do: [manifest: %{app: :mishka_panel_buttons}]
    defp ships("permissions", _bundle), do: [manifest: %{permissions: @permissions}]

    defp ships("all", bundle) do
      pages = fn _site -> [%{path: "/panel"}] end
      [manifest: %{bundle_path: bundle, pages: pages, permissions: @permissions}]
    end

    @impl true
    def render(assigns) do
      ~H"""
      <ExtensionInstallerPanel.first_run_screen
        setup={@extension_install}
        id="panel"
        title="The panel"
        blurb="A panel."
        allowed?={true}
      />
      """
    end
  end

  defp setup_of(site), do: %{app: :mishka_panel_buttons, noun: "panel", site_id: site.id}

  defp ids(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.attribute("id")

  test "the doctor button keeps its id unless given another, and opens the same modal" do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_panel_buttons, "0.0.1")
    attrs = %{setup: setup_of(site), id: "panel", allowed?: true}

    header = render_component(&ExtensionInstallerPanel.doctor_button/1, attrs)

    phone =
      render_component(
        &ExtensionInstallerPanel.doctor_button/1,
        Map.put(attrs, :button_id, "panel-phone-open")
      )

    assert ids(header) == ["panel-open"]
    assert ids(phone) == ["panel-phone-open"]

    for html <- [header, phone] do
      assert html =~ "#panel-doctor"
      assert html =~ "#panel-checks"
    end
  end

  test "the badge keeps its id unless given another, and opens the installer" do
    site = create_site!()
    attrs = %{setup: setup_of(site), id: "panel", allowed?: true}

    header = render_component(&ExtensionInstallerPanel.badge/1, attrs)

    phone =
      render_component(
        &ExtensionInstallerPanel.badge/1,
        Map.put(attrs, :button_id, "panel-phone-badge")
      )

    assert ids(header) == ["panel-badge"]
    assert ids(phone) == ["panel-phone-badge"]
    for html <- [header, phone], do: assert(html =~ ~s(phx-click="extension_open"))
  end

  # WHAT SETTING IT UP ADDS, in the words of whoever owns the site.
  describe "the first screen" do
    setup do
      site = create_site!()

      :ok =
        SiteState.save(%{
          id: site.id,
          name: site.name,
          host: site.host,
          priority: 0,
          active: true
        })

      on_exit(fn -> SiteState.delete(site.id) end)

      path = Path.join(System.tmp_dir!(), "panel-#{System.unique_integer([:positive])}.json")
      components = [%{"name" => "card"}, %{"name" => "list"}]
      File.write!(path, Jason.encode!(%{"version" => "1.0.0", "components" => components}))
      on_exit(fn -> File.rm(path) end)

      %{site: site, bundle: path}
    end

    # The screen as a dashboard mounts it. What the extension ships is named, since a manifest holds
    # functions and a session holds none.
    defp first_screen(site_id, ships, bundle \\ nil) do
      session = %{"site_id" => site_id, "ships" => ships, "bundle" => bundle}
      {:ok, _view, html} = live_isolated(build_conn(), Dashboard, session: session)

      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      # The marks a message puts around what it interpolates, for a right-to-left page.
      |> String.replace(["\u2068", "\u2069"], "")
    end

    test "names only what an extension with nothing but permissions adds", %{site: site} do
      text = first_screen(site.id, "permissions")

      assert text =~ "Adds 2 things you can allow people to do. Anything already there"
      for absent <- ["permission name", "component", "block", "page"], do: refute(text =~ absent)
    end

    test "counts all three of an extension that ships them", %{site: site, bundle: bundle} do
      assert first_screen(site.id, "all", bundle) =~
               "Adds 1 ready-made page, 2 blocks to build pages with, 2 things you can allow people to do."

      assert first_screen(nil, "all", bundle) =~ "Adds ready-made pages, 2 blocks"
    end

    test "promises no part of an extension that ships none, or did not say", %{site: site} do
      assert first_screen(site.id, "nothing") =~
               "Turns the panel on for this site, and adds nothing else."

      assert first_screen(site.id, "unsaid") =~ "Adds what the panel needs on this site."
    end
  end
end
