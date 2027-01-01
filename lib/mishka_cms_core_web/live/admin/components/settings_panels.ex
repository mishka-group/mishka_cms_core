# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.SettingsPanels do
  @moduledoc """
  The tabs an extension adds to the settings page, on the `"settings:panels"` mishka_installer
  event, as a card is added to the Preferences tab on `"account:security:cards"` (`SecurityCards`).
  The core adds none itself: a tab is drawn only while some plugin answers.

  A panel is `%{id: String.t(), label: String.t(), icon: String.t(), priority: integer(), ...}`
  plus what draws it, one of:

    * `module: module()` — a LiveComponent, drawn with `id`, `current_user` and `picked_site`;
    * `render: (assigns -> Phoenix.LiveView.Rendered.t())` — a function component, called with
      `%{id: id, current_user: user, picked_site: site_id}`.

  `picked_site` is the site the page shows: a site admin's own, the one a master picked on the page,
  and `nil` while a master looks at every site. A panel that reads none of it works as before.

  It may also carry a `description:` shown under the label. `id` is the tab's address
  (`/admin/dashboard/settings?tab=<id>`), so it must not be a settings category's name; low
  `priority` comes first, after the settings categories.

  ## A panel for every site

  Settings an extension defines (`MishkaCmsCore.Settings.define/3`, scope `:site` or `:both`) are
  listed for every site with nothing added. A panel that draws something of its own which exists once
  for each site lists it with the same component while `picked_site` is `nil`, in place of asking a
  master to pick a site, and opens a site's own form at `?tab=<id>&site=<site id>`, where
  `picked_site` is that site:

      <.live_component
        :if={is_nil(@picked_site)}
        module={MishkaCmsCoreWeb.Live.Admin.Components.SiteRows}
        id="import-sites"
        current_user={@current_user}
        read={&MyApp.Import.rows/1}
      />

  `picked_site` is what the page shows and no permission: the panel's action still checks whose site
  its actor may change.

  A plugin is handed `%{panels: [], current_user: user}` and answers `{:reply, %{panels: panels}}`
  with its own added. It sees who is asking, so it may answer nothing for a user who may not use
  its tab. A panel with a missing field, an `id` already taken or neither (or both) of `module` and
  `render` is dropped.

      use MishkaInstaller.Event.Hook, event: "settings:panels"

      def call(%{panels: panels, current_user: user} = data),
        do: {:reply, %{data | panels: panels ++ [panel(user)]}}

      defp panel(_user),
        do: %{id: "import", label: "Import", icon: "hero-arrow-down-tray", priority: 10, module: MyApp.ImportPanel}
  """

  @type panel :: %{
          required(:id) => String.t(),
          required(:label) => String.t(),
          required(:icon) => String.t(),
          required(:priority) => integer(),
          optional(:description) => String.t(),
          optional(:module) => module(),
          optional(:render) => (map() -> term())
        }

  @event "settings:panels"

  @doc """
  The panels to draw for `user`, low priority first. `taken` is the ids already used by the page's
  own tabs; a panel with one of them is dropped.
  """
  @spec collect(map() | nil, [String.t()]) :: [panel()]
  def collect(user, taken \\ []) do
    case MishkaInstaller.Event.Hook.call(@event, %{panels: [], current_user: user}) do
      %{panels: panels} when is_list(panels) ->
        panels
        |> Enum.filter(&(panel?(&1) and &1.id not in taken))
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(&{&1.priority, &1.id})

      _nothing ->
        []
    end
  end

  defp panel?(%{id: id, label: label, icon: icon, priority: priority} = panel)
       when is_binary(id) and is_binary(label) and is_binary(icon) and is_integer(priority),
       do: drawn_by?(panel)

  defp panel?(_other), do: false

  @doc """
  Whether a plugin's entry names exactly one way to draw it: a LiveComponent `module:` or a
  function component `render:` taking one argument. The admin top bar's items
  (`MishkaCmsCore.Layouts.TopbarItems`) are checked the same way.
  """
  @spec drawn_by?(map()) :: boolean()
  def drawn_by?(%{module: module} = entry) when is_atom(module) and not is_nil(module),
    do: not is_map_key(entry, :render)

  def drawn_by?(%{render: render} = entry) when is_function(render, 1),
    do: not is_map_key(entry, :module)

  def drawn_by?(_entry), do: false
end
