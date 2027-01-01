# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Templates.SiteCell do
  @moduledoc """
  The site a row belongs to, for a master looking at every site at once (All sites,
  `MishkaCmsCore.Accounts.AdminSite`): rows of many sites sit in one list, and each says whose it is.
  A master in one picked site, and a site's admin, see rows of one site only and are never shown it.

  A gervaz table with a plain Site column needs nothing from here: its `ui type :site` column
  (`MishkaGervaz.Table.Types.Column.Site`) is drawn only while the table reads across sites. This
  module is for what draws a row itself, a custom table template or a page's own list:

    * `shown?/1` says whether the viewer is shown a row's site: given a gervaz table's state, it is
      `MishkaGervaz.Table.Templates.Shared.across_tenants?/1`; given a page's assigns, the
      `:all_sites` the core's hook puts there; given any map with a `current_user`, whether that user
      is a master with no site picked;
    * `name/1` is the row's site name, read with the row (`preload do master [:site] end`, or a
      `site_name` a read over every site carries), and no query of its own;
    * `cell/1` draws it, the same quiet cell gervaz's Site column draws, and nothing for a viewer
      `shown?/1` refuses.

      <SiteCell.cell record={record} state={@static_state} />

  `label/0` is the column's heading, and `of_sites/2` the rows a Site filter with a "Global" choice
  keeps.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaGervaz.Table.Templates.Shared
  alias MishkaGervaz.Table.Types.Column.Site
  alias MishkaGervaz.Table.Web.State

  @ui MishkaCmsCoreWeb.UIAdapters.Admin

  @doc "The heading of a Site column."
  @spec label() :: String.t()
  def label, do: gettext("Site")

  @doc """
  Whether the viewer of `state` is shown a row's site: a gervaz table's state that reads across
  sites, a page's assigns with `all_sites: true`, or a map whose `current_user` is a master with no
  site picked. `false` for anything else.
  """
  @spec shown?(map() | nil) :: boolean()
  def shown?(%State{} = state), do: Shared.across_tenants?(state)
  def shown?(%{all_sites: all_sites?}) when is_boolean(all_sites?), do: all_sites?
  def shown?(%{current_user: %{site_id: nil} = user}), do: AdminSite.master?(user)
  def shown?(_state), do: false

  @doc """
  The name of `record`'s site: its loaded `site`'s name, else the `site_name` it carries, else an
  empty string.
  """
  @spec name(map()) :: String.t()
  def name(%{site: %{name: name}}) when is_binary(name), do: name
  def name(%{site_name: name}) when is_binary(name), do: name
  def name(_record), do: ""

  @doc """
  `query` narrowed to what a Site filter picked: the rows of those sites, and with the filter's own
  choice for no site (`include_nil`) those of none, the masters'.
  """
  @spec of_sites(Ash.Query.t(), term()) :: Ash.Query.t()
  def of_sites(query, picked) do
    case picked |> List.wrap() |> Enum.split_with(&(&1 in ["__nil__", :nil_value])) do
      {[], ids} -> Ash.Query.filter(query, site_id in ^ids)
      {_no_site, ids} -> Ash.Query.filter(query, is_nil(site_id) or site_id in ^ids)
    end
  end

  @doc """
  The site cell of `record` for the viewer of `state` (see `shown?/1`): the site's name in gervaz's
  Site column cell, an empty cell for a row whose site was not read, and nothing at all for a viewer
  who is not shown it.
  """
  attr :record, :map, required: true
  attr :state, :map, required: true, doc: "A gervaz table's state, a page's assigns or a viewer."

  @spec cell(map()) :: Phoenix.LiveView.Rendered.t()
  def cell(assigns) do
    assigns =
      assigns
      |> assign(:shown?, shown?(assigns.state))
      |> assign(:ui, @ui)

    ~H"""
    <span :if={@shown?} data-role="site-cell">
      {Site.render(name(@record), nil, @record, @ui)}
    </span>
    """
  end
end
