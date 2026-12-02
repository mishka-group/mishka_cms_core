# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Templates.SiteCellTest do
  @moduledoc """
  A row says whose it is only to a master looking at every site at once
  (`MishkaCmsCoreWeb.Templates.SiteCell`): a gervaz table that reads across sites, a page on All
  sites, a master with no site picked. A master in one site and a site's admin never see it.
  """
  use MishkaCmsCore.DataCase, async: true

  import Phoenix.LiveViewTest

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCoreWeb.Templates.SiteCell
  alias MishkaGervaz.Table.Web.State

  setup do
    site = create_site!(name: "site-a", host: "a.test")
    {:ok, site: site, master: create_user!(), admin: create_user!(site_id: site.id)}
  end

  test "a gervaz table shows it only while it reads across sites", %{
    master: master,
    admin: admin,
    site: site
  } do
    assert SiteCell.shown?(State.init("pages", Page, master))
    refute SiteCell.shown?(State.init("pages", Page, admin))
    refute SiteCell.shown?(State.init("pages", Page, AdminSite.acting(master, site.id)))
  end

  test "a page's assigns and a bare viewer say the same", %{
    master: master,
    admin: admin,
    site: site
  } do
    assert SiteCell.shown?(%{all_sites: true, current_user: master})
    refute SiteCell.shown?(%{all_sites: false, current_user: master})
    assert SiteCell.shown?(%{current_user: master})
    refute SiteCell.shown?(%{current_user: AdminSite.acting(master, site.id)})
    refute SiteCell.shown?(%{current_user: admin})
    refute SiteCell.shown?(%{current_user: nil})
    refute SiteCell.shown?(nil)
  end

  test "the name is read from the row, never looked up" do
    assert SiteCell.name(%{site: %{name: "site-a"}}) == "site-a"
    assert SiteCell.name(%{site_name: "site-b"}) == "site-b"
    assert SiteCell.name(%{site: %Ash.NotLoaded{}}) == ""
    assert SiteCell.name(%{}) == ""
  end

  test "the cell draws the name for a master on All sites and nothing for anyone else", %{
    master: master,
    admin: admin
  } do
    record = %{site: %{name: "site-a"}}

    drawn = render_component(&SiteCell.cell/1, record: record, state: %{current_user: master})
    assert drawn =~ "site-a"
    assert drawn =~ ~s(data-role="site-cell")

    hidden = render_component(&SiteCell.cell/1, record: record, state: %{current_user: admin})
    refute hidden =~ "site-a"
  end
end
