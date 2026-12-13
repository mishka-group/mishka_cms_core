# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.Extensions do
  @moduledoc """
  Which extensions can install themselves onto a site, and the one call that asks one to.

  ## There is no registry here, because there already is one

  An earlier draft of this invented a second event to ask "who is installable?". It was not needed:
  `MishkaInstaller.Event.Event` IS that registry. A plugin subscribing to `installer:extension:install`
  has already told the installer it exists, under which OTP app, at which priority, depending on
  which other events, and whether an operator has switched it off — all persisted, all read back
  with one call.

  So SUBSCRIBING IS DECLARING. `installable/0` reads the records; nothing is kept in sync by hand,
  and an extension that is not installed cannot appear in a list it never registered with.

  What each record carries, and what we do NOT write ourselves:

  | we need | the record's field |
  | --- | --- |
  | which extension | `:extension`, the OTP app |
  | what to call it on screen | `:extra`, below |
  | the order to offer them in | `:priority` |
  | switched off everywhere | `:status` |
  | one extension before another | `:depends`, with cycles already refused |

  ## `:extra` is the only shape we define

  `Event.register/3` takes it from the plugin's own `initial:` and re-reads it on every upgrade, so
  a label changed in a new release reaches installs that registered under the old one:

      use MishkaInstaller.Event.Hook,
        event: "installer:extension:install",
        initial: %{
          priority: 50,
          extra: [%{label: "Blog", summary: "Posts, categories, tags and their pages", fields: []}]
        }

  `fields` is `[]` for an extension that needs nothing asked, and a list of
  `%{name:, label:, type:, required?:}` for one that does — the installer draws them and hands the
  answers back in `install/4`.

  `nav` is the links a site's visitors reach the extension by, `[%{label:, path:}]` (a path behind
  the page's language) or `[%{label:, to:}]` (a literal path, for pages that answer no language),
  each label a `gettext_noop` of `MishkaCmsCore.Gettext`:

      extra: [%{label: "Blog", summary: "…", fields: [], nav: [%{label: gettext_noop("Blog"), path: "/blog"}]}]

  A link with `signed_in_only: true` is drawn only for a signed-in visitor (a page of one's own
  account), and is otherwise added and held as every other link is.

  The first install of the extension on a site adds them to the site's header menu
  (`MishkaCmsCore.Install.StarterContent.add_nav_link/2`), whether the installer, the dev seeds or
  a dashboard's Set up button asked: once, never over a link the header already has, and never
  again on a later run, so a link the owner removed in the header editor stays removed. The dev
  sites' `Dev` dropdown lists them too (`MishkaCmsCore.Install.Seeds.nav/0`), so the two never
  disagree.

  ## Installing

  `install/4` fires the event once. Every subscribed plugin sees it and ignores a `key` that is not
  its own; the one whose key it is appends its report to `:reports`. That is the plain
  `MishkaInstaller` transform chain — the payload goes out, comes back, and what came back is what
  the screen shows.

  ## The payload

      %{
        site_id: "…",   # the site to install onto
        key: "…",       # whose install this is; a plugin ignores any other
        answers: %{},   # what the operator typed for this extension's own `fields`
        reports: [],    # where the plugin whose key it is appends its report
        ask: :install,  # what is asked: an install, the only question there is
        actor: user     # OR `nil`
      }

  `:actor` IS PART OF THE CONTRACT, not a convenience. A plugin must hand it to whatever writes —
  `MishkaCmsCore.Runtime.ExtensionProvision.ensure!/4` takes it as `actor:` — so the rows land under
  the resource's own policy and the version history says who asked for them. `nil` means there is no
  session behind the call, which is true of the installer wizard and of the dev seeds, and those
  write as the system. The extension's permission names are the one exception: a name is shared by
  every site and creating one is a master's action, so the system writes them whoever asked.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaCmsCore.Install.StarterContent
  alias MishkaCmsCore.Runtime.PageProvision
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.Event
  alias MishkaInstaller.Event.Hook

  @event "installer:extension:install"

  # A plugin that is only registered, one the operator has switched off, or one the installer is
  # holding because something it depends on is not running, is not offered — `Hook.call/2` would not reach it either, and a row in
  # a picker that does nothing when ticked is worse than no row.
  @offerable [:started, :restarted]

  @typedoc """
  One extension that can install itself. `key` is the OTP app as a string, which is what
  `install/4` is given back and what a plugin matches on. `label`, `summary` and `fields` come from
  the first map of the plugin's `:extra`; `extra` is the whole list, for an event whose plugins
  declare more than one map (`MishkaCmsCore.Install.Seeds` reads its parts from it).
  """
  @type entry :: %{
          key: String.t(),
          app: atom(),
          plugin: module(),
          label: String.t(),
          summary: String.t(),
          fields: [map()],
          nav: [nav_link()],
          extra: [map()],
          status: atom(),
          priority: integer()
        }

  @typedoc "A link of an extension's `nav`; see the moduledoc."
  @type nav_link ::
          %{
            required(:label) => String.t(),
            required(:path) => String.t(),
            optional(:signed_in_only) => true
          }
          | %{
              required(:label) => String.t(),
              required(:to) => String.t(),
              optional(:signed_in_only) => true
            }

  @doc "The event an extension subscribes to in order to be installable."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Every extension registered against the event, whatever its status, in the order they are offered.

  Use `offered/0` for the list a picker should draw; this one is for a screen that has to explain
  why something is missing from it.
  """
  @spec installable() :: [entry()]
  def installable, do: registered(@event)

  @doc """
  Every plugin registered against `event`, whatever its status, read as an `t:entry/0` and in the
  order they are offered.

  Any event whose plugins declare themselves in an `:extra` is read with it, so a second list of who
  subscribed is never kept by hand. `MishkaCmsCore.Install.Seeds.plugins/1` reads `installer:seed`
  through it.
  """
  @spec registered(String.t()) :: [entry()]
  def registered(event) do
    :event
    |> Event.get(event)
    |> List.wrap()
    |> Enum.map(&entry/1)
    |> Enum.sort_by(&{&1.priority, &1.label})
  end

  @doc """
  The plugins of `event` a picker should draw: `registered/1` without the ones nothing would reach.
  `event` defaults to `installer:extension:install`, so `offered/0` is `installable/0` filtered.
  """
  @spec offered(String.t()) :: [entry()]
  def offered(event \\ @event), do: Enum.filter(registered(event), &(&1.status in @offerable))

  @doc """
  Asks the extension named by `key` to install itself onto `site_id`, and returns what it did.

  `answers` are the values the operator typed for the extension's own `fields`, empty for one that
  asked for none. The return is the extension's report — `%{permissions:, components:, pages:,
  snippets:, renamed_pages:, skipped_pages:}` — or `{:error, reason}` when no plugin answered to that key, so
  a caller can say "nothing installed it" rather than "it worked and did nothing".
  """
  @spec install(String.t(), String.t() | atom(), map(), map() | nil) ::
          {:ok, PageProvision.report() | map()} | {:error, term()}
  def install(site_id, key, answers \\ %{}, actor \\ nil) when is_binary(site_id) do
    first? = not installed?(site_id, key)

    payload = %{
      site_id: site_id,
      key: to_string(key),
      answers: answers,
      reports: [],
      ask: :install,
      # WHO PRESSED IT, carried to the extension that does the writing. The installer's own wizard
      # runs before there is a user and sends nothing; a dashboard sends the session's, and every
      # row the extension writes is then written as them.
      actor: actor
    }

    case @event |> Hook.call(payload) |> reports(payload) do
      [%{error: message}] ->
        # A PLUGIN THAT CAUGHT ITS OWN FAILURE STILL FAILED. It rescues so that one extension cannot
        # take the installer down with it, and says so in the report — which a caller must read as a
        # refusal, or a screen says "installed" over a site that got half of it.
        {:error, {:extension_failed, message}}

      [report] ->
        # MARKED AFTER IT RAN, and only when it ran. A site whose install raised keeps looking like
        # what it is — not set up — so its menu goes on offering to finish rather than opening a
        # dashboard onto pages that are not there.
        mark_installed!(site_id, key, Map.get(report, :version), actor)
        if first?, do: add_nav(site_id, to_string(key))

        {:ok, report}

      [] ->
        {:error, :no_plugin_answered}

      [_ | _] = many ->
        # TWO PLUGINS ANSWERING TO ONE KEY is a mistake in whichever of them took a name that is not
        # its app's, and taking the first would hide it. The install already happened — both of them
        # ran — so this says so rather than pretending one did.
        Logger.error("[Installer] #{length(many)} plugins answered to #{inspect(key)}")
        {:error, {:several_plugins_answered, length(many)}}
    end
  end

  # THE FIRST INSTALL ON A SITE PUTS THE EXTENSION IN ITS HEADER MENU, and only the first: a later
  # run finds the site set up and leaves the header as its owner has it.
  defp add_nav(site_id, key) do
    for %{key: ^key, nav: nav} <- installable(),
        link <- nav,
        do: StarterContent.add_nav_link(site_id, link)
  end

  @doc """
  The links in `nav`, an `:extra`'s `nav` as it was registered: each `%{label:, path:}` or
  `%{label:, to:}`, with any other entry left out.
  """
  @spec nav(term()) :: [nav_link()]
  def nav(nav), do: nav |> List.wrap() |> Enum.flat_map(&nav_link/1)

  defp nav_link(link) when is_map(link) do
    case {field(link, :label), field(link, :path), field(link, :to)} do
      {label, path, _to} when is_binary(label) and is_binary(path) ->
        [signed_in_only(%{label: label, path: path}, link)]

      {label, nil, to} when is_binary(label) and is_binary(to) ->
        [signed_in_only(%{label: label, to: to}, link)]

      _not_a_link ->
        []
    end
  end

  defp nav_link(_link), do: []

  defp signed_in_only(nav_link, link) do
    case field(link, :signed_in_only) do
      true -> Map.put(nav_link, :signed_in_only, true)
      _everyone -> nav_link
    end
  end

  @doc """
  The settings an extension's `settings:register` plugin should add so its own tab carries both of
  the per-site answers this module reads.

      Settings.definitions() ++ Extensions.settings(:mishka_blog, "blog")

  There are two of them and they are not the same question:

    * `<app>.installed` is STATE — the version this site was set up at, or blank for a site that
      never was. It is what decides whether the extension's menu opens on its dashboard or on its
      installer, so it is not editable: an admin typing a version into it would claim an install
      that never happened. `mark_installed!/4` writes it.
    * `<app>.active` is a PREFERENCE — the switch that hides the extension from this site. Off is
      not an uninstall: nothing is deleted, the menu is simply not drawn, and switching it back on
      brings everything back.

  Per-site, because both answers are: one site may run the blog and another never want it.

  The switch takes the setting area, as a setting declaring no permission of its own does. The
  install record is written by the admin who ran the install, and setting a site up takes the site
  area (`MishkaCmsCore.Runtime.ExtensionProvision.required/1`), so it takes the site area or the
  setting area; the settings page shows it read-only, to them alone.
  """
  @spec settings(atom(), String.t()) :: [map()]
  def settings(app, category) do
    [
      Settings.define("#{app}.installed", :string,
        category: category,
        scope: :site,
        editable?: false,
        permission: ["admin:dashboard:runtime:site", "admin:dashboard:setting"],
        # `:extension`, NOT the app name. `MishkaCmsCore.Runtime.Setting` constrains `source` to
        # `[:core, :extension, :plugin]`, and a value outside it is refused by the resource — which
        # the settings screen reports only as "some settings could not be saved".
        source: :extension,
        label: gettext_noop("Set up at version"),
        description:
          gettext_noop(
            "Blank until this site has been set up. Written by the installer, not by hand."
          )
      ),
      Settings.define("#{app}.active", :boolean,
        category: category,
        scope: :site,
        default: true,
        permission: "admin:dashboard:setting",
        source: :extension,
        label: gettext_noop("Active on this site"),
        description:
          gettext_noop(
            "Off hides this extension's menu and stops its pages being served here. Nothing is deleted — switch it back on and everything returns."
          )
      )
    ]
  end

  @doc """
  Records that `site_id` has been set up with `app`, at `version`.

  Written after the install rather than before it, so a run that failed halfway leaves the site
  looking like what it is — not set up — and the menu keeps offering to finish the job.
  """
  @spec mark_installed!(String.t(), atom() | String.t(), String.t() | nil, map() | nil) :: :ok
  def mark_installed!(site_id, app, version, actor \\ nil) do
    recorded(
      actor,
      write_installed(actor, "#{app}.installed", version || "unknown", site_id),
      app,
      site_id
    )
  end

  # THE WIZARD STILL RAISES, because it always did: `Settings.put/3` writes with `authorize?: false`
  # and a refusal there is a broken deployment, not a decision — and the wizard is the one caller
  # that can still do something about it.
  defp recorded(nil, result, _app, _site_id) do
    {:ok, _setting} = result
    :ok
  end

  # AN ADMIN'S CLICK DOES NOT. `Settings.put_as/4` goes through policies and can genuinely answer
  # `{:error, _}`, and this runs AFTER the extension has already written its components and its
  # pages — raising would take an install that worked down with it, outside every rescue on the way.
  # The site goes on looking un-set-up, and pressing Install again writes only what is missing and
  # records it.
  defp recorded(_actor, {:ok, _setting}, _app, _site_id), do: :ok

  defp recorded(_actor, {:error, reason}, app, site_id) do
    Logger.error(
      "[Installer] #{app} installed on #{site_id} but could not be recorded: #{inspect(reason)}"
    )

    :ok
  end

  # THE SETTINGS ARÇADE ALREADY HAS BOTH DOORS — see `MishkaCmsCore.Settings.put_as/4`, which picks
  # the master or the tenant action from the actor. Writing the system one for an admin's own click
  # was the whole of what was wrong here: the row said a site was set up and nothing said who.
  defp write_installed(nil, key, value, site_id), do: Settings.put(key, value, site_id: site_id)

  defp write_installed(actor, key, value, site_id),
    do: Settings.put_as(actor, key, value, site_id: site_id)

  @doc """
  The version `site_id` was set up with, or `nil` for a site that never was.
  """
  @spec installed_version(String.t(), atom() | String.t()) :: String.t() | nil
  def installed_version(site_id, app) do
    case Settings.get("#{app}.installed", nil, site_id) do
      version when is_binary(version) and version != "" -> version
      _never -> nil
    end
  end

  @doc """
  Whether `site_id` already has `app` — which is what sends an admin to the dashboard rather than
  the installer.

  The record `mark_installed!/4` writes after an install is the whole answer: a site carrying no
  record has never been set up with `app`, whatever pages it holds.
  """
  @spec installed?(String.t(), atom() | String.t()) :: boolean()
  def installed?(site_id, app), do: is_binary(installed_version(site_id, app))

  @doc """
  Whether `app` is switched on for `site_id` — `true` unless somebody turned it off.

  A site that has never been set up is still ACTIVE: the switch says whether the extension is
  wanted here, and a site that wants it but has not run the installer is exactly who the installer
  screen is for.
  """
  @spec active?(String.t(), atom() | String.t()) :: boolean()
  def active?(site_id, app), do: Settings.get("#{app}.active", true, site_id) != false

  @doc """
  Whether the settings key `key` is an extension's `active?/2` switch, as `settings/2` declares it.
  """
  @spec active_key?(String.t()) :: boolean()
  def active_key?(key), do: String.ends_with?(key, ".active")

  # WHAT CAME BACK, OR WHAT WENT OUT. A plugin answering with something that is not the payload —
  # a bare atom, a list, nothing at all — must leave the caller where it started rather than take
  # the screen down with a `BadMapError`, which is the convention every other event caller in this
  # codebase already follows.
  defp reports(%{reports: reports}, _sent) when is_list(reports), do: reports

  defp reports(other, sent) do
    Logger.error("[Installer] #{@event} answered #{inspect(other)}, expected the payload back")
    Map.fetch!(sent, :reports)
  end

  defp entry(record) do
    extras = record |> Map.get(:extra) |> List.wrap()
    extra = List.first(extras) || %{}
    app = Map.get(record, :extension)

    %{
      key: to_string(app),
      app: app,
      plugin: Map.get(record, :name),
      label: field(extra, :label) || humanise(app),
      summary: field(extra, :summary) || "",
      fields: extra |> field(:fields) |> List.wrap(),
      nav: extra |> field(:nav) |> nav(),
      extra: extras,
      status: Map.get(record, :status),
      priority: Map.get(record, :priority) || 100
    }
  end

  # An `:extra` written in a plugin's `initial:` is an ordinary map, but it has been through Mnesia
  # and a struct builder on the way here, so it is read for either kind of key rather than assumed.
  defp field(extra, key) when is_map(extra),
    do: Map.get(extra, key) || Map.get(extra, to_string(key))

  defp field(_extra, _key), do: nil

  @doc """
  The name an extension is shown under when its plugin declares no label: `mishka_blog` is "Blog".
  A label is not required, and an app name reads better in a list than a blank.
  """
  @spec humanise(atom() | String.t() | nil) :: String.t()
  def humanise(nil), do: gettext("Unnamed extension")

  def humanise(app) do
    app
    |> to_string()
    |> String.replace_prefix("mishka_", "")
    |> String.split("_")
    |> Enum.map_join(" ", &String.capitalize/1)
  end
end
