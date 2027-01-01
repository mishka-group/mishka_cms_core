# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Dashboard.Runtime.SettingsSites do
  @moduledoc """
  What every site has for the settings of one tab, for the list a master on All sites sees on the
  settings page (`MishkaCmsCoreWeb.Live.Admin.Components.SiteRows`).

  It is built from the definitions alone: every `:site` and `:both` setting
  (`MishkaCmsCore.Settings.define/3`) a master may write is in it, in the section it is declared in,
  so an extension's settings are listed with nothing added to them. A site's row holds the settings
  its own form would show (`MishkaCmsCore.Settings.visible?/2`): a provider's fields only where that
  provider is the one chosen.

  Everything is read from the settings cache, so a page of sites costs no query. A `:secret` is said
  to be set or not (`MishkaCmsCore.Settings.sites_with_own/1`,
  `MishkaCmsCore.Settings.secret_set?/2`); it is neither opened nor handed on.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.{Captcha, Localized, Mail, Settings}
  alias MishkaCmsCore.Runtime.Resources.Actions.SiteSettings
  alias MishkaCmsCoreWeb.Live.Admin.Components.SiteRows

  @longest 200

  @typedoc "Settings listed together: one group of a tab, its title `nil` for those in no group."
  @type section :: %{
          id: String.t(),
          title: String.t() | nil,
          definitions: [Settings.definition()]
        }

  @doc """
  The settings of `tab` a site may have a value of its own for, as far as `user` may write them, in
  their groups. A setting shown only while another holds a value, such as a provider's key, is in
  that one's section, so a site's row says both.
  """
  @spec sections(String.t(), map() | nil) :: [section()]
  def sections(tab, user) do
    definitions =
      tab
      |> Settings.definitions()
      |> Enum.filter(&(&1.scope in [:site, :both] and Settings.writable?(&1, user)))

    groups = Map.new(definitions, &{&1.key, &1.group})
    by_group = Enum.group_by(definitions, &home(&1, groups))

    definitions
    |> Enum.map(&home(&1, groups))
    |> Enum.uniq()
    |> Enum.with_index(
      &%{id: "sites-section-#{&2}", title: Settings.text(&1), definitions: by_group[&1]}
    )
  end

  defp home(%{shown_while: key}, groups) when is_map_key(groups, key), do: groups[key]
  defp home(%{group: group}, _groups), do: group

  @doc "The sites that set at least one of `definitions` themselves."
  @spec with_own([Settings.definition()]) :: MapSet.t(String.t())
  def with_own(definitions) do
    Enum.reduce(definitions, MapSet.new(), fn %{key: key}, sites ->
      key |> Settings.sites_with_own() |> MapSet.union(sites)
    end)
  end

  @doc """
  The rows of `sites` for `listed`, the definitions of one section, as `SiteRows` reads them.
  `opts`:

    * `:tab` — every definition of the tab, whose values decide which of them a site shows;
    * `:user` — who looks;
    * `:change` — `(site_id -> path)`, where the row's Change opens the site's own form.

  A switch whose value for every site holds it on (`resolve: :any`) says so whatever the site set. A
  site that can send no email says why beside its provider, and so does one whose chosen captcha
  cannot be asked; a site that chose no captcha has nothing wrong.
  """
  @spec rows([SiteRows.site()], [Settings.definition()], keyword()) ::
          {:ok, %{String.t() => SiteRows.row()}}
  def rows(sites, listed, opts) do
    settings = Enum.map(listed, &setting/1)
    {:ok, Map.new(sites, &{&1.id, row(&1, settings, Map.new(opts))})}
  end

  defp row(site, settings, %{tab: tab, user: user, change: change}) do
    values = Map.new(tab, &{&1.key, SiteSettings.current(&1, site.id, user)})
    shown = Enum.filter(settings, &Settings.visible?(&1.definition, values))

    %{
      values: Enum.map(shown, &value(&1, site)),
      actions: [%{key: "change", label: gettext("Change"), patch: change.(site.id)}],
      problems: Enum.flat_map(shown, &problem(&1.definition.key, site.id, values))
    }
  end

  defp setting(definition) do
    {source, inherited} = inherited(definition)

    %{
      definition: definition,
      label: Settings.text(definition.label) || definition.key,
      names: names(definition),
      own: Settings.sites_with_own(definition.key),
      source: source,
      inherited: inherited,
      held?: definition.resolve == :any and inherited == true
    }
  end

  defp inherited(%{type: :secret, scope: :both, resolve: resolve, key: key})
       when resolve != :own,
       do: if(Settings.secret_set?(key, nil), do: {:every_site, true}, else: {:default, false})

  defp inherited(%{type: :secret}), do: {:default, false}

  defp inherited(%{scope: :both, resolve: resolve, key: key, default: default})
       when resolve != :own do
    case Settings.get(key) do
      unset when unset in [nil, default] -> {:default, default}
      every_site -> {:every_site, every_site}
    end
  end

  defp inherited(%{default: default}), do: {:default, default}

  defp names(%{options: options}) when is_function(options, 0),
    do: Map.new(options.(), &{&1.id, &1.label})

  defp names(%{options: options}) do
    Map.new(options, fn
      {label, value} -> {value, Settings.text(label)}
      value when is_binary(value) -> {value, Settings.text(value)}
      value -> {value, to_string(value)}
    end)
  end

  defp value(setting, site) do
    own? = MapSet.member?(setting.own, site.id)
    current = current(setting, own?, site.id)

    %{
      key: setting.definition.key,
      label: setting.label,
      text: text(setting, current),
      source: source(setting, own?),
      differs?: own? and not setting.held? and differs?(setting, current),
      reset?: own? and resets?(setting.definition),
      confirm: confirm(setting, site)
    }
  end

  defp current(%{held?: true}, _own?, _site_id), do: true
  defp current(%{definition: %{type: :secret}}, true, _site_id), do: true
  defp current(%{definition: %{key: key}}, true, site_id), do: Settings.get_own(key, nil, site_id)
  defp current(%{inherited: inherited}, false, _site_id), do: inherited

  defp source(%{held?: true}, _own?), do: :held
  defp source(_setting, true), do: :own
  defp source(%{source: source}, false), do: source

  defp differs?(%{definition: %{type: :secret}}, _current), do: true
  defp differs?(%{inherited: inherited}, current), do: plain(current) != plain(inherited)

  defp resets?(%{type: :secret}), do: false
  defp resets?(definition), do: definition.reset and definition.editable?

  defp confirm(%{source: :every_site, label: label}, site) do
    gettext("Reset “{$setting}” on {$site}? It then uses the value for every site.",
      setting: label,
      site: site.name
    )
  end

  defp confirm(%{label: label}, site),
    do: gettext("Reset “{$setting}” on {$site} to its default?", setting: label, site: site.name)

  defp problem("mailer.provider", site_id, _values),
    do: site_id |> Mail.not_sending() |> List.wrap()

  defp problem("security.captcha.provider" = key, site_id, values) do
    case values[key] do
      off when off in [nil, "", "none"] -> []
      _chosen -> site_id |> Captcha.not_asked() |> List.wrap()
    end
  end

  defp problem(_key, _site_id, _values), do: []

  defp text(%{definition: %{type: :secret}}, true), do: gettext("Set")
  defp text(%{definition: %{type: :secret}}, false), do: gettext("Not set")

  defp text(%{definition: %{type: :boolean, inverted: inverted}}, value) do
    case value in [true, "true"] != inverted do
      true -> gettext("On")
      false -> gettext("Off")
    end
  end

  defp text(%{names: names}, value) when is_map_key(names, value), do: names[value]
  defp text(_setting, blank) when blank in [nil, "", []], do: gettext("Empty")
  defp text(_setting, list) when is_list(list), do: list |> Localized.list() |> shortened()
  defp text(_setting, value), do: value |> plain() |> shortened()

  defp shortened(text) do
    case String.split_at(text, @longest) do
      {whole, ""} -> whole
      {start, _rest} -> start <> "…"
    end
  end

  defp plain(value) when is_list(value), do: Enum.join(value, ",")
  defp plain(value), do: to_string(value)
end
