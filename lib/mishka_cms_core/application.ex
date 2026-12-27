# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @dashboard_widgets [
    MishkaCmsCore.Dashboard.Widgets.OverviewMetrics,
    MishkaCmsCore.Dashboard.Widgets.SiteOverview,
    MishkaCmsCore.Dashboard.Widgets.RuntimeHealth,
    MishkaCmsCore.Dashboard.Widgets.RecentActivity,
    MishkaCmsCore.Dashboard.Widgets.UsersSummary,
    MishkaCmsCore.Dashboard.Widgets.QuickActions,
    MishkaCmsCore.Dashboard.Widgets.CmsStatus
  ]

  @doc """
  The core dashboard widget plugins. Each is supervised so it self-registers on the
  `dashboard:widgets` event once `mishka_installer` is ready (the plugin retries until then), and
  `MishkaCmsCore.Dashboard.WidgetSettings` walks this same list to register each widget's own
  settings with the Settings page — so the two can never disagree about which widgets exist.
  """
  @spec dashboard_widgets() :: [module()]
  def dashboard_widgets, do: @dashboard_widgets

  # Notification producer plugins — each reacts to an existing `<app>:<resource>:after_<action>`
  # event and hands off to `MishkaCmsCore.Notify.deliver/3`.
  @notify_producers [
    MishkaCmsCore.Notify.Producers.PermissionsChanged
  ]

  # A page's share card refreshed after the page is saved, on `cms_core:page:after_save` — the same
  # event an extension's plugin would listen on (`MishkaCmsCore.Runtime.ShareCard`) — and the
  # share-card queue scaled when its Share-card workers setting is saved, on
  # `cms_core:setting:after_save` (`MishkaCmsCore.Runtime.ShareCardQueue`). Every card of a site is
  # looked at again when its address, name, logo or name's translation changes, and the core answers
  # `runtime:share_card:targets` with its pages (`MishkaCmsCore.Runtime.ShareCard.redraw_all/2`).
  @share_card_plugins [
    MishkaCmsCore.Runtime.PageShareCard,
    MishkaCmsCore.Runtime.ShareCardQueue,
    MishkaCmsCore.Runtime.PageShareCardTargets,
    MishkaCmsCore.Runtime.SiteShareCards,
    MishkaCmsCore.Runtime.SettingShareCards,
    MishkaCmsCore.Runtime.TranslationShareCards
  ]

  # What is kept of a site's icons dropped when its App icon or Favicon setting is saved, on
  # `cms_core:setting:after_save`, and when the media file either names is replaced, on
  # `cms_core:media:after_save` (`MishkaCmsCore.Runtime.SiteIcon`). And the icons named in the head of
  # every admin page, on `RootHtml.MetaTags` (`MishkaCmsCore.Runtime.AdminSiteIcons`).
  @site_icon_plugins [
    MishkaCmsCore.Runtime.SettingSiteIcons,
    MishkaCmsCore.Runtime.MediaSiteIcons,
    MishkaCmsCore.Runtime.AdminSiteIcons
  ]

  # A site's own head code entries, drawn on its public pages through `runtime:page:head`
  # (`MishkaCmsCore.Runtime.SiteHeadCode`), the event extensions add their head tags on.
  @head_code_plugins [MishkaCmsCore.Runtime.SiteHeadCode]

  # `settings:register` plugins — the core widgets' settings under the General tab, and every
  # sidebar entry's position/visibility switches under the Sidebar tab.
  @settings_plugins [
    MishkaCmsCore.Dashboard.WidgetSettings,
    MishkaCmsCore.Sidebar.MenuSettings
  ]

  # Account notices as plugins on the sign-in events they answer: the account is emailed when its
  # two-step sign-in is turned off and when one of its recovery codes is used, and an admin of a
  # site that recommends two-step sign-in is reminded at each sign-in until it has one.
  @account_notices [
    MishkaCmsCore.Accounts.User.Notices.SecondFactorTurnedOff,
    MishkaCmsCore.Accounts.User.Notices.RecoveryCodeUsed,
    MishkaCmsCore.Accounts.User.Notices.TwoStepReminder
  ]

  # `mail:providers` plugins — the email providers a site can pick on the Email tab. An extension
  # adds one the same way (see `MishkaCmsCore.Mail.Provider`).
  @mail_providers [
    MishkaCmsCore.Mail.Providers.Resend,
    MishkaCmsCore.Mail.Providers.DevMailbox
  ]

  # Built-in plugins on `media:providers`. An extension can register another store.
  @media_providers [
    MishkaCmsCore.Runtime.Media.Providers.Local,
    MishkaCmsCore.Runtime.Media.Providers.S3
  ]

  # `captcha:providers` plugins — the captchas a site can pick on the Security tab. An extension adds
  # one the same way (see `MishkaCmsCore.Captcha.Provider`).
  @captcha_providers [
    MishkaCmsCore.Captcha.Providers.Turnstile,
    MishkaCmsCore.Captcha.Providers.Recaptcha,
    MishkaCmsCore.Captcha.Providers.HCaptcha
  ]

  # THE REGISTRY EVERY PLUGIN BELOW REGISTERS IN, WHEN THE LIBRARY DID NOT START IT ITSELF.
  # `MishkaInstaller.Application` picks its own supervision tree in a COMPILE-TIME branch on
  # `MishkaInstaller.__information__().env`, and that reads an exported `MIX_ENV` BEFORE the
  # `:project_env` our config sets. So whether the Mnesia registry exists comes down to whether
  # `MIX_ENV` happened to be exported in the shell that built `deps/` — one `MIX_ENV=test mix
  # deps.update` flips it, and nothing in this repo changes.
  #
  # It is not merely late when it is missing. Every plugin's `handle_continue` sits in
  # `:mnesia.wait_for_tables/2` for six seconds, so whoever brings Mnesia up afterwards stops it
  # first and kills all of them at once — eleven deaths is past any supervisor's restart intensity,
  # and the extension's whole plugin tree goes down with them, silently, before the first test runs.
  #
  # Started here, ahead of the first plugin, because `:mishka_cms_core` is a dependency of every
  # extension and of the host: its application starts before theirs in every environment. Whatever
  # the library did start is left to it. `MishkaInstaller.Event.Discovery`, the library's fourth
  # child from 0.1.19, is listed when the installer this build compiled has it.
  @installer_released [
    MishkaInstaller.Installer.CompileHandler,
    MishkaInstaller.Event.EventHandler,
    MishkaInstaller.MnesiaRepo
  ]

  @installer_children @installer_released ++
                        Enum.filter([MishkaInstaller.Event.Discovery], &Code.ensure_loaded?/1)

  # `sidebar:status` plugins: the core's own line at the bottom of the sidebar, the background jobs
  # given up on in the window (`MishkaCmsCore.Layouts.SidebarStatus`).
  @sidebar_status_plugins [MishkaCmsCore.Layouts.SidebarStatus.FailedJobs]

  # `agent:operations` plugins — the installer steps and the runtime's own records the core keeps
  # receipts for. An extension declares its own operations the same way (see
  # `MishkaCmsCore.Agent.Operation`).
  @agent_operations [
    MishkaCmsCore.Agent.Installer,
    MishkaCmsCore.Agent.Runtime
  ]

  # `agent:actions` plugins — every action of the core's own domains an agent may call, each left
  # out with its reason (see `MishkaCmsCore.Agent.Actions`). An extension declares its own the same way.
  @agent_actions [MishkaCmsCore.Agent.CoreActions]

  # `agent:prechecks` plugins — what the core's own actions certainly refuse an agent, said before
  # a person is asked to approve the call (see `MishkaCmsCore.Agent.Prechecks`).
  @agent_prechecks [MishkaCmsCore.Agent.CorePrechecks]

  # `knowledge:sources` plugins: the site's live pages as a source Mishka Automation's Knowledge
  # searches where they are (`MishkaCmsCore.Runtime.KnowledgePages`); nothing listens without it.
  @knowledge_sources [MishkaCmsCore.Runtime.KnowledgePages]

  # `installer:seed` plugins — the core's own parts, first and run once, which every extension's
  # parts build on (`MishkaCmsCore.Install.Seeds`).
  @seed_plugins [MishkaCmsCore.Install.CoreSeed]

  @doc """
  Every mishka_installer plugin the core ships, and exactly the plugins `start/2` supervises. A plugin
  left out of it never registers, so the event it listens on never reaches it.
  """
  @spec plugins() :: [module()]
  def plugins,
    do:
      @dashboard_widgets ++
        @notify_producers ++
        @settings_plugins ++
        @share_card_plugins ++
        @site_icon_plugins ++
        @head_code_plugins ++
        @mail_providers ++
        @media_providers ++
        @captcha_providers ++
        @account_notices ++
        @agent_operations ++
        @agent_actions ++
        @agent_prechecks ++ @sidebar_status_plugins ++ @knowledge_sources ++ @seed_plugins

  @doc """
  The parts of `mishka_installer`'s own tree this application has to supervise, in the library's
  order — none of them when the library's compiled-in branch supervises them itself.
  """
  @spec installer_children() :: [module()]
  def installer_children,
    do: @installer_children -- MishkaInstaller.Application.supervised_children()

  @doc """
  Every child of `mishka_installer`'s own tree, in the library's order: what the library supervises
  when its compiled-in branch says to, and what `installer_children/0` takes from when it does not.
  """
  @spec installer_tree() :: [module()]
  def installer_tree, do: @installer_children

  @doc """
  Makes `Tz.TimeZoneDatabase` (the `tz` package, the IANA zones compiled in) Elixir's time zone
  database when none is set, so every site, extension and setting can move a date into any zone
  (`DateTime.shift_zone/2`) with no config of the host's. A host that set its own with
  `config :elixir, :time_zone_database, ...` keeps it. Called once at boot.
  """
  @spec put_time_zone_database() :: :ok
  def put_time_zone_database do
    case Calendar.get_time_zone_database() do
      Calendar.UTCOnlyTimeZoneDatabase -> Calendar.put_time_zone_database(Tz.TimeZoneDatabase)
      _set -> :ok
    end
  end

  @doc """
  Makes `MishkaCmsCore.Localized.gervaz_date/2` the `:date_formatter` of `MishkaGervaz`, so a gervaz
  table's date column and media card write a month or a weekday name in the reader's language. A
  host that set its own with `config :mishka_gervaz, :date_formatter, ...` keeps it. Called once at
  boot.
  """
  @spec put_gervaz_date_formatter() :: :ok
  def put_gervaz_date_formatter do
    case Application.fetch_env(:mishka_gervaz, :date_formatter) do
      {:ok, _set} ->
        :ok

      :error ->
        Application.put_env(
          :mishka_gervaz,
          :date_formatter,
          {MishkaCmsCore.Localized, :gervaz_date}
        )
    end
  end

  @doc """
  Makes the clock of a gervaz table and form the one of the site the page works in
  (`MishkaCmsCore.Runtime.TimeZones.current/0`), so a time typed in a form means the time its pages
  show and "Created at" counts the site's days. A host that set its own with
  `config :mishka_gervaz, :time_zone, ...` keeps it, with its own words for a zone. Called once at boot.
  """
  @spec put_gervaz_time_zone() :: :ok
  def put_gervaz_time_zone do
    if Application.get_env(:mishka_gervaz, :time_zone) == nil do
      Application.put_env(:mishka_gervaz, :time_zone, {MishkaCmsCore.Runtime.TimeZones, :current})

      Application.put_env(
        :mishka_gervaz,
        :time_zone_name,
        {MishkaCmsCore.Runtime.TimeZones, :name}
      )
    end

    :ok
  end

  @impl true
  def start(_type, _args) do
    :ok = MishkaCmsCore.Runtime.Handlers.BootHandler.new_boot_id()
    :ok = put_time_zone_database()
    :ok = MishkaCmsCore.Runtime.Media.allow_loaders!(:picture)
    :ok = MishkaCmsCore.Isolated.warn_ignored_mode()
    :ok = put_gervaz_date_formatter()
    :ok = put_gervaz_time_zone()

    # Runtime module compilation picks its supervisor partition off this counter, so it exists
    # before anything can compile a page, layout or component.
    :persistent_term.put(:module_compiler_partition_counter, :atomics.new(1, signed: false))

    # A page, layout, component or error page is compiled while the node serves, and again at each save
    # and each check of one. Compiling a module's body makes a module of its own for it
    # (`elixir_compiler_1`, `_2`, …), which Elixir does not take back: an atom and 3 to 12 KB of code a
    # compile. An interpreted body makes none, and the compiled module is the same.
    Code.put_compiler_option(:module_definition, :interpreted)

    # `MishkaCmsCore.PubSub` first: every resource broadcasts on it, and the editor's `Presence`
    # tracks on it. `:mishka_cms_core` is a dependency of every extension and of the host, so its
    # application starts before theirs and the PubSub is up before any of their children. What needs
    # the host's repo or endpoint is the host's to start, in the order `MishkaCmsCore.Supervision`
    # gives it.
    #
    # `RenderMetrics` is started here rather than by the host, like the other runtime states, because
    # nothing outside the core reads or writes it: a host that never lists it still gets the
    # component preview's render times. `Authoring.CodeCheckMemo`, what the page and error page code
    # check already compiled, is the same. `Sidebar.Counts`, the sidebar status row's short-lived
    # counts (`Layouts.SidebarStatus`), the agent receipts' store and the Finch instance
    # `Runtime.SafeFetch` connects through likewise need nothing of the host's.
    children =
      [{Phoenix.PubSub, name: MishkaCmsCore.PubSub}] ++
        installer_children() ++
        [
          {AshAuthentication.Supervisor, [otp_app: :mishka_cms_core]},
          MishkaCmsCore.Runtime.RenderMetrics,
          MishkaCmsCore.Runtime.Authoring.CodeCheckMemo,
          MishkaCmsCore.Sidebar.Counts,
          MishkaCmsCore.Layouts.SidebarStatus,
          MishkaCmsCore.Agent.ReceiptStore,
          MishkaCmsCore.Runtime.SafeFetch
        ] ++
        plugins()

    MishkaCmsCore.Activity.Sources.Oban.attach()
    MishkaCmsCore.Activity.Sources.RuntimeCompile.attach()
    MishkaCmsCore.PluginRegistrations.attach()
    MishkaCmsCore.Runtime.Compilers.SitemapCompiler.attach()
    :ok = MishkaCmsCore.Runtime.LiveViewHelpers.carry_into_tasks()

    opts = [strategy: :one_for_one, name: MishkaCmsCore.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
