# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Web.SiteAddressDisplayTest do
  @moduledoc """
  The admin shows a site's stored ACE addresses in Unicode where that is safe: the site details
  modal and the Sites table read `bücher.de`, while a look-alike such as the Cyrillic `аррӏе.com`
  stays visibly `xn--80ak6aa92e.com`. A link still opens the stored ACE address.
  """
  use MishkaCmsCore.DataCase, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Runtime.Site
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteDetailsModal

  @moduletag :unit

  defp unique, do: System.unique_integer([:positive])

  defp modal(site) do
    render_component(&SiteDetailsModal.modal/1,
      site_modal: %{record: site, active_tab: "overview"},
      current_user: %{site_id: nil}
    )
  end

  defp cell(site, column) do
    %{render: render, format: format} = MishkaGervaz.Resource.Info.Table.column(Site, column)

    case render do
      nil -> format.(Map.fetch!(site, column))
      render -> site |> render.() |> rendered_to_string()
    end
  end

  test "the details modal shows a safe name in Unicode and a look-alike in ACE form" do
    n = unique()

    site =
      create_site!(
        host: "bücher#{n}.de",
        frontend_domain: "https://bücher#{n}.de:8443",
        allowed_origins: ["https://аррӏе#{n}.com"]
      )

    html = modal(site)

    assert html =~ "https://bücher#{n}.de:8443"
    assert html =~ ~r/Make \x{2068}?bücher#{n}\.de\x{2069}? the master site\?/u
    assert html =~ ~r/href="https?:\/\/#{site.host}(:\d+)?\/robots\.txt"/
    assert [_shown] = Regex.run(~r/https:\/\/xn--[a-z0-9-]+\.com/, html)
    refute html =~ "аррӏе"
  end

  test "the Sites table shows the domain in Unicode and keeps a look-alike origin in ACE form" do
    n = unique()

    site =
      create_site!(
        host: "bücher#{n}.de",
        allowed_origins: ["https://аррӏе#{n}.com", "https://xn--bcher-kva.de"]
      )

    assert cell(site, :domain) =~ "https://bücher#{n}.de"
    assert ["https://xn--" <> _look_alike, "https://bücher.de"] = cell(site, :allowed_origins)
  end
end
