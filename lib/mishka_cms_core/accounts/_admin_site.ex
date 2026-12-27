# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.AdminSite do
  @moduledoc """
  The site a master's admin pages show: one site, or every site at once.

  A site user (a user with a `site_id`) belongs to one site, and every admin page reads and writes
  that site. A master (`site_id` nil) belongs to none and picks in the admin top bar: one site, or
  **All sites**. The pick is the master's own preference (`setting/0`, through
  `MishkaCmsCore.Settings.put_user/3`), so it holds for every page, a reload and a new tab. It is
  the one place a site switcher writes (`keep/2`) and every page reads (`chosen/1`), so two pages
  never disagree on which site the master is looking at.

  An admin page follows the pick with one line, `on_mount MishkaCmsCore.Accounts.AdminSite`:

    * with one site picked, the page gets the master as the admin of that site: `current_user`
      has the site's `site_id` and its `site` loaded, so every read of the page and every
      mishka_gervaz table on it is that site's alone, and the page draws itself as for a site
      admin (no site picker, the site's own topics);
    * with All sites, or nothing picked yet, the master is left as they are (`site_id` nil): reads
      go across sites (`:master_read`) and gervaz labels each row with its site;
    * a site user is left as they are, whatever a master picked.

  The page tells its times on the clock of the site it shows, and on the Global one for All sites
  (`MishkaCmsCore.Runtime.TimeZones.put_site/1`).

  The page also gets `:admin_site`: `"all"` (`all/0`) or the id of the site it shows, and
  `:all_sites`: `true` only for a master looking at every site at once, the one viewer whose page
  reads across sites and says whose each row is; `false` for a master in one picked site, a site
  user and nobody.

  A master the hook hands a page as one site's admin is still a master (`master?/1`): the hook marks
  them with Ash metadata, so `chosen/1` and `keep/2` read and write their pick as before, and the
  top bar's switcher (`MishkaCmsCore.Layouts.SiteSwitcher`) is still drawn for them. An extension
  whose pages work in a site of their own choosing (a record's, say) hands the page the master as
  that site's admin with `acting/2`, the same mark and no query.

  A pick made on one page reaches every other open admin page of the same master on `topic/1`, as
  the message `{:admin_site_chosen, chosen}`, and those pages mount again where they are, query and
  all (`here/1`, `push_navigate/2`, `replace: true`), live and without reloading the browser's page. A page with
  a hook of its own hears the same message on the same topic and goes where it likes.

  Reading the pick runs no query: the preference comes from the settings cache and the site from
  `MishkaCmsCore.Runtime.States.SiteState`. A page with one site picked loads that site once, for
  `current_user.site`.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, push_navigate: 2]

  alias MishkaCmsCore.Runtime.Site
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Runtime.TimeZones
  alias MishkaCmsCore.Settings

  require Ash.Query

  @setting "admin.site"
  @all "all"
  @message :admin_site_chosen
  @acting :admin_site_master

  @doc "The key of the master's own preference that holds the site they picked."
  @spec setting() :: String.t()
  def setting, do: @setting

  @doc "The pick that means every site."
  @spec all() :: String.t()
  def all, do: @all

  @doc """
  The address an admin page mounts again at when its master picks another site: the page's path
  (`current_path`) with its query (`current_query`), both kept by `MishkaCmsCore.Layouts.Nav` from
  the address the page was opened or patched to, so a tab or a filter the query holds stays. The
  admin's home when the page knows no path.

      here(%{current_path: "/admin/dashboard/settings", current_query: "tab=automation"})
      #=> "/admin/dashboard/settings?tab=automation"
  """
  @spec here(map()) :: String.t()
  def here(assigns) do
    case {assigns[:current_path], assigns[:current_query]} do
      {nil, _query} -> "/admin/dashboard"
      {path, query} when query in [nil, ""] -> path
      {path, query} -> path <> "?" <> query
    end
  end

  @doc "The topic every open admin page of the master `user_id` hears their pick on."
  @spec topic(String.t()) :: String.t()
  def topic(user_id), do: "admin_site:#{user_id}"

  @doc """
  Whether `user` is a master: a user with no site, or a master a page was handed as one site's
  admin (`acting/2`, this hook). `false` for a site user and for nobody.
  """
  @spec master?(map() | nil) :: boolean()
  def master?(%{__metadata__: %{@acting => true}}), do: true
  def master?(%{site_id: nil, id: user_id}) when is_binary(user_id), do: true
  def master?(_user), do: false

  @doc """
  `master` as the admin of the site `site_id`: `site_id` set, and marked as a master
  (`master?/1`) so their pick stays theirs to read and change. No query; `site` is not loaded.
  """
  @spec acting(map(), String.t()) :: map()
  def acting(master, site_id) when is_binary(site_id),
    do: Ash.Resource.put_metadata(%{master | site_id: site_id}, @acting, true)

  @doc """
  `user` as a page that follows the pick has them, for what every page says alike, whether it follows
  the pick or not (the bell's needs, the sidebar's numbers and status card): a master as the admin of
  the site they picked, a master of no site on All sites, also on a page that works in a site of its
  own; a site user and nobody as they are. No query; `site` is the page's own, loaded only where the
  page loaded it.
  """
  @spec as_chosen(map() | nil) :: map() | nil
  def as_chosen(user), do: as_chosen(user, chosen(user))

  defp as_chosen(%{site_id: site_id} = user, site_id), do: user
  defp as_chosen(master, @all), do: %{master | site_id: nil}
  defp as_chosen(master, site_id) when is_binary(site_id), do: acting(master, site_id)
  defp as_chosen(nobody, nil), do: nobody

  @doc """
  The site `user`'s admin pages show: a site user's own site; for a master, the active site they
  picked, else `"all"` (All sites, nothing picked, or a picked site that is gone or inactive);
  `nil` for nobody.
  """
  @spec chosen(map() | nil) :: String.t() | nil
  def chosen(user), do: chosen(master?(user), user)

  defp chosen(true, %{id: user_id}), do: picked(user_id)
  defp chosen(false, %{site_id: site_id}) when is_binary(site_id), do: site_id
  defp chosen(false, _nobody), do: nil

  defp picked(user_id) do
    case Settings.get_user(@setting, user_id) do
      site_id when is_binary(site_id) and site_id != @all ->
        (active?(site_id) && site_id) || @all

      _all_or_nothing ->
        @all
    end
  end

  @doc """
  Keeps `chosen` (`"all"` or an active site's id) as what master `user` looks at, and tells their
  other open admin pages (`topic/1`). Anybody else, or any other value, is `{:error, :refused}`
  and nothing is written. One write.
  """
  @spec keep(map() | nil, String.t()) :: :ok | {:error, :refused}
  def keep(%{id: user_id} = user, chosen) when is_binary(chosen) do
    with true <- master?(user),
         true <- chosen == @all or active?(chosen),
         {:ok, _kept} <- Settings.put_user(@setting, chosen, user_id) do
      Phoenix.PubSub.broadcast_from(
        MishkaCmsCore.PubSub,
        self(),
        topic(user_id),
        {@message, chosen}
      )

      :ok
    else
      _refused -> {:error, :refused}
    end
  end

  def keep(_user, _chosen), do: {:error, :refused}

  @doc false
  def on_mount(:default, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %{site_id: nil} = master -> {:cont, follow(socket, master)}
      user -> {:cont, one_site(socket, chosen(user))}
    end
  end

  defp one_site(socket, chosen) do
    socket
    |> assign(:admin_site, chosen)
    |> assign(:all_sites, false)
  end

  defp follow(socket, master) do
    chosen = chosen(master)
    viewer = as_admin_of(master, chosen)
    :ok = TimeZones.put_site(viewer.site_id)

    socket
    |> assign(:current_user, viewer)
    |> assign(:admin_site, chosen)
    |> assign(:all_sites, chosen == @all)
    |> hear_picks(master)
  end

  defp as_admin_of(master, @all), do: master

  defp as_admin_of(master, site_id) do
    site =
      Site
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> Ash.Query.filter(id == ^site_id)
      |> Ash.read_one!(authorize?: false)

    %{acting(master, site_id) | site: site}
  end

  defp hear_picks(socket, master) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(master.id))
      attach_hook(socket, :admin_site, :handle_info, &picked_elsewhere/2)
    else
      socket
    end
  end

  defp picked_elsewhere({@message, chosen}, %{assigns: %{admin_site: chosen}} = socket),
    do: {:halt, socket}

  defp picked_elsewhere({@message, _another}, socket) do
    new_socket = push_navigate(socket, to: here(socket.assigns), replace: true)
    {:halt, new_socket}
  end

  defp picked_elsewhere(_message, socket), do: {:cont, socket}

  defp active?(site_id) do
    match?({:ok, %{active: true}}, SiteState.get(site_id))
  end
end
