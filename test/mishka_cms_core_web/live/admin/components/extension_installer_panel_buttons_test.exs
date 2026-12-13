# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanelButtonsTest do
  @moduledoc """
  The header's "Not set up" badge and its doctor button can be drawn a second time, such as in a
  phone's row when the header is hidden there: `button_id` names the second button, which still
  opens the one installer or the one doctor modal.
  """
  # The installed mark is read through the settings cache, a process every test shares.
  use MishkaCmsCore.DataCase, async: false

  import MishkaCmsCore.Test.Factory
  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel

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
end
