# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Handlers.BootHandler do
  @moduledoc """
  Application boot handler for MishkaCms runtime system initialization and asset compilation.

  The `BootHandler` orchestrates the complete startup sequence for the MishkaCms runtime system,
  managing the loading of sites, compilation of templates and modules, and initialization of
  various runtime states. It ensures all essential components are properly loaded and compiled
  before the application becomes available to serve requests.

  ## Features

  * **Parallel Boot Process**: Executes multiple initialization tasks concurrently for optimal startup time
  * **Site Management**: Loads and caches site configurations in optimized batches
  * **Template Compilation**: Compiles pages, layouts, components, and error pages into runtime modules
  * **Asset Pipeline Integration**: Creates compilation jobs for CSS and JavaScript assets
  * **Error Recovery**: Provides detailed error reporting and graceful failure handling
  * **Performance Optimization**: Uses adaptive batch sizing based on dataset size
  * **Resource Cleanup**: Manages temporary files and cleans up stale Oban jobs

  ## Boot Process Overview

  The boot process executes the following tasks in parallel:

  1. **Site Loading**: Loads all active sites into `SiteState` for efficient lookups
  2. **Component Compilation**: Compiles reusable UI components into runtime modules
  3. **Error Page Compilation**: Builds error handling pages for each site
  4. **Layout Compilation**: Compiles page layouts and templates
  5. **JavaScript Hooks**: Processes JS hooks for Phoenix LiveView integration
  6. **Page Compilation**: Compiles individual content pages
  7. **Asset Jobs**: Schedules CSS and JavaScript compilation jobs

  Once they are done, every open site's sitemap is built on this node (`build_sitemaps/0`).

  ## A node that does not serve the site

  Every node that starts the application boots, and only one whose endpoint serves the site
  (`serving?/0`) touches the compile jobs the nodes share: it cancels the ones a previous run left
  (`take_over_compile_jobs/1`) and queues its sites' CSS/JS bundles (`queue_boot_jobs/0`). A
  standalone node — a `mix run` script, a release's `eval`, `iex -S mix` — compiles its own sites,
  pages and sitemaps as every node does, cancels no job and queues no bundle. It runs no job queue
  either when the host starts Oban with `oban_config/1`, so every job it inserts is the serving
  node's to run.

  ## Architecture Integration

  The BootHandler integrates with several MishkaCms subsystems:

  * **SiteState**: Caches site configurations for runtime lookups
  * **WebRunTimeMetaDataState**: Stores page metadata and routing information
  * **ModuleCompilerHandler**: Handles dynamic module compilation
  * **RuntimeCompilerWorker**: Manages background asset compilation via Oban
  * **TailwindCompiler**: Generates CSS assets for each site

  ## Performance Configuration

  The boot process automatically adapts to dataset sizes:

      # Batch configuration scales with data volume
      # <= 1,000 items:    batch_size: 1,000,  chunk_size: 250
      # <= 5,000 items:    batch_size: 2,000,  chunk_size: 500
      # <= 20,000 items:   batch_size: 5,000,  chunk_size: 1,000
      # <= 100,000 items:  batch_size: 10,000, chunk_size: 2,000
      # > 100,000 items:   batch_size: 20,000, chunk_size: 5,000

  ## Template and Asset Management

  The BootHandler creates template files for Tailwind CSS compilation:

      # Template files are organized by site and type:
      # priv/static/temp/runtime/
      # ├── site1/
      # │   ├── page/
      # │   ├── layout/
      # │   ├── component/
      # │   └── error/
      # ├── site2/
      # │   └── ...
      # └── __global__/
      #     └── ...

  ## Production Considerations

  * **Startup Time**: Boot time scales with data volume; typical startup: 1-5 seconds
  * **Memory Usage**: Sites and metadata are cached in memory for performance
  * **Concurrency**: Uses all available CPU cores for parallel compilation
  * **Resource Cleanup**: Automatically cleans up stale Oban jobs and temporary files
  * **Error Recovery**: Failed individual items don't prevent overall boot success
  * **Asset Pipeline**: Integrates with background job processing for asset compilation
  """
  use GenServer
  require Ash.Query
  require Logger

  alias MishkaCmsCore.Runtime.Resources.Changes.InternalName
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Runtime.Handlers.ModuleCompilerHandler
  alias MishkaCmsCore.Runtime.Helpers
  alias MishkaCmsCore.Runtime.States.WebRunTimeMetaDataState
  alias MishkaCmsCore.Runtime.Compilers.KeptBundles
  alias MishkaCmsCore.Runtime.Compilers.TailwindCompiler
  alias MishkaCmsCore.Runtime.Compilers.JavaScriptCompiler
  alias MishkaCmsCore.Runtime.Compilers.SitemapCompiler
  alias MishkaCmsCore.Runtime.Authoring.CodeAudit
  alias MishkaCmsCore.Runtime.PageLanguageBackfill
  alias MishkaCmsCore.Runtime.ShareCardQueue
  import Ecto.Query
  ####################################################################################
  ########################### (▰˘◡˘▰) Client API (▰˘◡˘▰) #############################
  ####################################################################################
  @doc """
  Starts the BootHandler GenServer as part of the application supervision tree.

  This function is typically called automatically by the application supervisor.
  The BootHandler runs as a named process and immediately begins the boot sequence
  upon initialization.

  ## Parameters

  * `opts` - Optional GenServer options (defaults to empty list)

  ## Return Values

  * `{:ok, pid}` - Successfully started the GenServer
  * `{:error, reason}` - Failed to start the GenServer

  ## Examples

      # Manual start (usually not needed as it's supervised)
      {:ok, pid} = BootHandler.start_link()

      # Start with custom GenServer options
      {:ok, pid} = BootHandler.start_link(debug: [:trace])

  ## Supervision Tree Integration

      # In your application.ex
      children = [
        # ... other processes
        MishkaCmsCore.Runtime.Handlers.BootHandler
      ]
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @status_key {__MODULE__, :status}

  @doc """
  Where this node's boot is, read without a call, so a health probe gets an answer while the boot
  is still compiling:

  * `:initializing` - the boot is running, or no BootHandler has started on this node (a test run,
    which starts none)
  * `:ready` - every site is loaded, every precompiled page, layout, component and error page is
    built, and the sites' CSS/JS jobs are queued
  * `{:failed, reason}` - a boot task failed; `reason` names the tasks

  `MishkaCmsCore.Runtime.Plugs.HealthPlug` reads it.
  """
  @spec get_status() :: :initializing | :ready | {:failed, term()}
  def get_status, do: :persistent_term.get(@status_key, :initializing)

  @doc false
  @spec put_status(:initializing | :ready | {:failed, term()}) :: :ok
  def put_status(status), do: :persistent_term.put(@status_key, status)

  ####################################################################################
  ########################### (▰˘◡˘▰) Server API (▰˘◡˘▰) #############################
  ####################################################################################
  @doc """
  When this node started — the moment every compile job created before it stopped describing
  anything: a serving node's boot cancels those still pending (`take_over_compile_jobs/1`) and
  compiles from the database itself, without a job.
  """
  @spec booted_at() :: DateTime.t()
  def booted_at do
    {since_boot, _since_last_call} = :erlang.statistics(:wall_clock)
    DateTime.add(DateTime.utc_now(), -since_boot, :millisecond)
  end

  @boot_id_key {__MODULE__, :boot_id}

  @doc """
  This running instance's own id, made when `:mishka_cms_core` starts (`new_boot_id/0`) and `nil`
  before then.

  Every bundle job a serving instance (`serving?/0`) queues carries it (`asset_job/4`), and
  MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker builds the job on the instance it names: the
  CSS, JS and sitemap a bundle job builds go into that instance's own
  `MishkaCmsCore.Runtime.States.AssetsState`. A deploy that starts the next instance beside the old
  one gives both the same `node()` and the same Oban queue; this id is what tells them apart. A
  standalone node's bundle job names no instance, and a serving one builds it.
  """
  @spec boot_id() :: String.t() | nil
  def boot_id, do: :persistent_term.get(@boot_id_key, nil)

  @doc """
  Gives this instance a new `boot_id/0`. Called once, by MishkaCmsCore.Application.start/2.
  """
  @spec new_boot_id() :: :ok
  def new_boot_id, do: :persistent_term.put(@boot_id_key, Ecto.UUID.generate())

  @doc """
  Whether this node serves the site: the host's endpoint (`config :mishka_cms_core, endpoint:`, in
  the `host_app:` it names) is set to serve, as `Phoenix.Endpoint.server?/2` reads it — `mix
  phx.server`, or `server: true`, which a release's `PHX_SERVER` sets. A node that does not is
  standalone: a `mix run` script, a release's `eval`, `iex -S mix`, a test run, and a node whose app
  names no endpoint.
  """
  @spec serving?() :: boolean()
  def serving? do
    with {:ok, host_app} <- Application.fetch_env(:mishka_cms_core, :host_app),
         {:ok, endpoint} <- Application.fetch_env(:mishka_cms_core, :endpoint) do
      Phoenix.Endpoint.server?(host_app, endpoint)
    else
      :error -> false
    end
  end

  @doc """
  What a boot does to the compile jobs already queued, before it compiles anything.

  A serving node (`serving?/0`) cancels every one a previous run left (`cancel_leftover_jobs/1`) and
  builds what they would have from the database, so a new instance supersedes the one it replaces. A
  standalone node cancels none, because the jobs it finds are the serving node's, and sends no queue
  signal: Oban addresses even a `local_only` one by the node's Oban name, which every BEAM on one
  machine shares, and so does every instance of a deploy. It says so in the log when it runs a queue
  anyway, which `oban_config/1` is the way to stop. Returns how many were cancelled.

  Options: `:oban`, the Oban instance, `Oban` by default.
  """
  @spec take_over_compile_jobs(keyword()) :: {:ok, non_neg_integer()}
  def take_over_compile_jobs(opts \\ []) do
    oban = Keyword.get(opts, :oban, Oban)

    if serving?() do
      cancel_leftover_jobs(oban)
    else
      Logger.info(
        "[BootHandler] This node does not serve the site: it leaves the compile jobs to the node that does, and builds no site's CSS/JS bundle."
      )

      if Oban.whereis(oban) && Oban.check_all_queues(oban) != [],
        do:
          Logger.warning(
            "[BootHandler] This node does not serve the site but runs Oban queues, so it can take the serving node's jobs. Start Oban with `MishkaCmsCore.Runtime.Handlers.BootHandler.oban_config/1`."
          )

      {:ok, 0}
    end
  end

  @doc """
  `config` with the Oban queues every loaded extension declares added to its `:queues`, so an
  extension's AshOban triggers have their queue without the host naming the extension. An
  extension declares its queues in its own application env, the way `mix.exs` sets it:

      def application do
        [mod: {MyExtension.Application, []}, env: [oban_queues: [my_extension: 10]]]
      end

  The host's own entry wins over an extension's of the same name, so the host can change a limit
  or pause a queue. Two extensions may declare the same queue: it runs once, as the one with the
  larger limit declares it, options and all, and a warning names both when they differ. A `:queues`
  of `false` or `nil` (a test that runs no queue) is kept as it is.
  `apps` are the applications read, every loaded one by default. The host wraps its config with it
  before `AshOban.config/2`, which refuses a trigger whose queue is not declared:

      {Oban,
       BootHandler.oban_config(
         AshOban.config(domains, BootHandler.extension_queues(Application.fetch_env!(:my_app, Oban)))
       )}
  """
  @spec extension_queues(keyword(), [atom()]) :: keyword()
  def extension_queues(config, apps \\ loaded_apps()) when is_list(config) do
    case Keyword.get(config, :queues, []) do
      queues when is_list(queues) ->
        Keyword.put(config, :queues, declared(apps, Keyword.keys(queues)) ++ queues)

      _no_queues ->
        config
    end
  end

  # One entry per queue: Oban does not start with a queue named twice. The host's are left out.
  defp declared(apps, hosts) do
    entries =
      for app <- Enum.sort(apps),
          {name, entry} <- declared_by(app),
          name not in hosts,
          do: {name, {app, entry}}

    for name <- entries |> Keyword.keys() |> Enum.uniq(),
        do: {name, shared_queue(name, Keyword.get_values(entries, name))}
  end

  defp shared_queue(name, declarations) do
    {app, kept} = Enum.max_by(declarations, fn {_app, entry} -> queue_limit(entry) end)

    if Enum.any?(declarations, fn {_app, entry} -> entry != kept end) do
      said = Enum.map_join(declarations, ", ", fn {app, entry} -> "#{app} #{inspect(entry)}" end)

      Logger.warning(
        "[BootHandler] The Oban queue #{inspect(name)} is declared differently by several extensions (#{said}). It runs as #{app} declares it, the larger limit. Name it in the host's own `queues:` to choose."
      )
    end

    kept
  end

  defp queue_limit(limit) when is_integer(limit), do: limit
  defp queue_limit(opts) when is_list(opts), do: opts |> Keyword.get(:limit) |> queue_limit()
  defp queue_limit(_unlimited), do: 0

  defp declared_by(app) do
    case Application.get_env(app, :oban_queues, []) do
      queues when is_list(queues) ->
        Enum.filter(queues, &match?({name, _limit} when is_atom(name), &1))

      _other ->
        []
    end
  end

  @doc """
  `base` with the Postgres extensions every loaded extension declares added after it, so a host's
  repo installs what an extension's tables need without naming the extension. An extension
  declares them in its own application env, the way it declares its queues: a name, or a module
  of `AshPostgres.CustomExtension` when the install must say something (such as a sentence when
  the server lacks the package):

      def application do
        [mod: {MyExtension.Application, []}, env: [postgres_extensions: [MyExtension.Pgvector]]]
      end

  The host's repo returns it from `installed_extensions/0`, which `mix ash.codegen` reads to write
  the migration that installs them:

      def installed_extensions, do: BootHandler.postgres_extensions(["ash-functions", "citext"])

  A name given twice is kept once; `apps` are the applications read, every loaded one by default.
  """
  @spec postgres_extensions([String.t() | module()], [atom()]) :: [String.t() | module()]
  def postgres_extensions(base, apps \\ loaded_apps()) when is_list(base) do
    apps
    |> Enum.sort()
    |> Enum.flat_map(&postgres_extensions_of/1)
    |> then(&(base ++ &1))
    |> Enum.uniq()
  end

  defp postgres_extensions_of(app) do
    case Application.get_env(app, :postgres_extensions, []) do
      names when is_list(names) -> Enum.filter(names, &(is_binary(&1) or is_atom(&1)))
      _other -> []
    end
  end

  defp loaded_apps, do: Enum.map(Application.loaded_applications(), &elem(&1, 0))

  @doc """
  The Oban config to start this node with: `config` as it is on a node that serves the site
  (`serving?/0`), and with no queue on one that does not. A `mix run` script, a release's `eval` or
  `iex -S mix` then runs none of the jobs the serving node is there to run: a page compile built into
  its own memory, a stylesheet into its own `AssetsState`, a share card drawn on it. A job it inserts
  still lands in the table they share, and a serving node takes it.

  The host wraps what it starts Oban with, after anything that reads its queues, such as
  `AshOban.config/2`:

      {Oban, BootHandler.oban_config(AshOban.config(domains, Application.fetch_env!(:my_app, Oban)))}

  A queue signal cannot do this once Oban runs: even a `local_only` one is addressed to the node's
  Oban name, and the serving node carries the same one — every BEAM on one machine does, and every
  instance of a deploy whose release names its node the same.
  """
  @spec oban_config(keyword()) :: keyword()
  def oban_config(config) when is_list(config) do
    if serving?(), do: config, else: Keyword.put(config, :queues, [])
  end

  @doc """
  Cancels every runtime compile job a previous run left pending or executing, in whichever queue it
  was put — the boot rebuilds what they would have. Other workers' jobs (mail, notifications) are
  left to `Oban.Lifeline`. Takes the Oban instance, `Oban` by default.
  """
  @spec cancel_leftover_jobs(Oban.name()) :: {:ok, non_neg_integer()}
  def cancel_leftover_jobs(oban \\ Oban) do
    query =
      Oban.Job
      |> where([j], j.state in ["available", "scheduled", "retryable", "executing"])
      |> where(worker: "MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker")

    Oban.cancel_all_jobs(oban, query)
  end

  @doc """
  Queues every open site's CSS/JS bundle job at the end of a serving node's boot
  (`create_assets_compilation_jobs/0`), and none on a standalone one (`serving?/0`).
  """
  @spec queue_boot_jobs() :: :ok | {:error, term()}
  def queue_boot_jobs do
    if serving?(), do: create_assets_compilation_jobs(), else: :ok
  end

  @doc """
  Whether the running Oban rescues jobs a stopped node left executing (`lifeline:` in the app's
  Oban config). Without it, a mail or notification job interrupted by a restart stays `executing`.
  """
  @spec lifeline?() :: boolean()
  def lifeline?, do: Enum.any?(Oban.config().plugins, &match?({Oban.Lifeline, _opts}, &1))

  @impl true
  def init(_opts) do
    :ok = put_status(:initializing)
    {:ok, %{started_at: System.monotonic_time(:millisecond)}, {:continue, :boot}}
  end

  @impl true
  def handle_continue(:boot, state) do
    Logger.info("[BootHandler] Starting boot process...")

    _ = take_over_compile_jobs()

    if Oban.config().testing == :disabled and not lifeline?(),
      do:
        Logger.warning(
          "[BootHandler] Oban runs without Lifeline: a job a restart interrupts stays executing. Add `lifeline: [rescue_after: {30, :minutes}]` to the app's Oban config."
        )

    status =
      case perform_boot() do
        :ok ->
          boot_time = System.monotonic_time(:millisecond) - state.started_at
          Logger.notice("[BootHandler] Boot completed in #{boot_time}ms")
          :ready

        {:error, reason} ->
          Logger.error("[BootHandler] Boot failed: #{inspect(reason)}")
          {:failed, reason}
      end

    :ok = put_status(status)
    {:noreply, state}
  end

  ####################################################################################
  ############################ (▰˘◡˘▰) Helpers (▰˘◡˘▰) ###############################
  ####################################################################################
  defp perform_boot do
    boot_start = System.monotonic_time(:millisecond)

    MishkaCmsCore.Install.refresh!()
    MishkaCmsCore.Settings.load_definitions()

    # The `:share_cards` queue starts paused, and draws once the stored number of workers is read.
    _ = ShareCardQueue.boot()

    # BEFORE THE COMPILES, because a compiled page carries its language group. A failure is reported
    # and the boot goes on: a page with no group still serves, and is given one when it is next saved
    # or first translated.
    case PageLanguageBackfill.run() do
      {:ok, 0} ->
        :ok

      {:ok, changed} ->
        Logger.info("[BootHandler] #{changed} pages given a language group of their own")

      {:error, reason} ->
        Logger.error("[BootHandler] Page language groups: #{inspect(reason)}")
    end

    toolchain = ensure_asset_toolchain()

    tasks = [
      Task.async(fn -> {:sites, load_sites()} end),
      Task.async(fn -> {:components, compile_components()} end),
      Task.async(fn -> {:error_pages, compile_error_pages()} end),
      Task.async(fn -> {:layouts, compile_layouts()} end),
      Task.async(fn -> {:js_hooks, create_js_hooks_template()} end),
      Task.async(fn -> {:pages, compile_pages()} end),
      Task.async(fn -> {:stylesheets, load_stylesheets()} end)
    ]

    results = Task.await_many(tasks, :timer.minutes(5))

    {_successful, failed} =
      Enum.split_with(results, fn
        {_name, :ok} -> true
        _ -> false
      end)

    _ = TailwindCompiler.compile_and_store_shared_base()
    _ = queue_boot_jobs()

    # AFTER `load_sites`, the only pass that fills `SiteState`, and here rather than in a job so
    # every node fills its own cache.
    _ = build_sitemaps()

    # AFTER the compiles, because `CodeSignature` names each unverified snippet as it turns it into
    # an inert clause and this is the total of those lines rather than a separate opinion. Reads
    # nothing at all unless a signing key is configured.
    _ = CodeAudit.report()

    boot_time = System.monotonic_time(:millisecond) - boot_start
    site_count = MishkaCmsCore.Runtime.States.SiteState.count()

    Logger.info("[BootHandler] #{site_count} sites booted in #{boot_time}ms")

    failed_names = Enum.map(failed, fn {name, _} -> name end) ++ toolchain

    if failed_names == [] do
      Logger.info("[BootHandler] All boot tasks completed successfully")
      :ok
    else
      Logger.error("[BootHandler] Boot tasks failed: #{inspect(failed_names)}")
      {:error, {:boot_tasks_failed, failed_names}}
    end
  end

  # AN ASSET TOOLCHAIN THAT WILL NOT INSTALL MUST NOT TAKE THE BOOT WITH IT. Both `ensure_installed/0`
  # calls download on a machine that has no binary yet, and both raise on a non-200, a bad checksum
  # or a DNS failure — so on an airgapped or proxied host an unguarded call crashed this GenServer,
  # and `:one_for_one` turned that into a restart loop that took the supervisor down. Everything the
  # site serves that is not a fresh bundle was fine.
  #
  # So the failure is recorded and the boot goes on: sites, pages and components still load, and the
  # compiles that actually need the binary fail on their own and say which one is missing. The names
  # ride out with the other boot failures, so the status is still `{:failed, _}` and nobody reads a
  # half-built runtime as a healthy one.
  defp ensure_asset_toolchain do
    [
      {:tailwind, &TailwindCompiler.ensure_installed/0},
      {:esbuild, &JavaScriptCompiler.ensure_installed/0}
    ]
    |> Enum.flat_map(fn {name, ensure} ->
      try do
        _ = ensure.()
        []
      rescue
        error ->
          Logger.error(
            "[BootHandler] #{name} is unavailable, continuing without it: #{Exception.message(error)}"
          )

          [name]
      end
    end)
  end

  @doc """
  Streams every site from the DB in tuned batches and upserts them into `SiteState`'s ETS cache,
  then the editions of their pages (`load_page_editions/0`) and their published head code
  (`load_head_codes/0`).

  This is the single site-cache loader: `perform_boot/0` runs it at startup, and
  `SiteState.handle_continue/2` reuses it to self-heal after an owner crash. Streaming (rather than
  materializing all rows at once) keeps memory bounded and startup fast even with tens of thousands
  of sites. A load error is logged and returned as `{:error, reason}` — a failure here must not
  abort boot or crash-loop the cache owner.
  """
  @spec load_sites() :: :ok | {:error, term()}
  def load_sites do
    site_count = Ash.count!(MishkaCmsCore.Runtime.Site, authorize?: false)

    if site_count == 0 do
      :ok
    else
      {batch_size, chunk_size} = get_optimal_batch_config(site_count)

      MishkaCmsCore.Runtime.Site
      |> Ash.Query.for_read(:master_read, %{}, authorize?: false)
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)
      |> Ash.stream!(batch_size: batch_size, authorize?: false)
      |> Stream.chunk_every(chunk_size)
      |> Stream.each(&save_sites/1)
      |> Stream.run()

      load_page_editions()
      load_head_codes()
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading sites: #{inspect(error)}")
      {:error, error}
  end

  # A site's pages answer once it is in `SiteState`, so its kept bundles are there before it.
  defp save_sites(sites) do
    :ok = sites |> Enum.map(& &1.name) |> KeptBundles.restore()

    sites
    |> Enum.map(
      &Map.take(&1, [
        :id,
        :name,
        :host,
        :priority,
        :active,
        :master,
        :mode,
        :frontend_domain,
        :allowed_origins
      ])
    )
    |> SiteState.save_batch()
  end

  @doc """
  Streams the language editions of every site's active pages into `SiteState`'s editions index —
  what `MishkaCmsCore.Runtime.PageEditions.editions/2` reads on every render instead of a query.

  Part of `load_sites/0`, so it runs at boot and whenever `SiteState` restarts, and from there on
  every write of a page keeps the index itself — on the node that wrote it through
  `MishkaCmsCore.Runtime.Resources.Notifiers.PageEditions`, and in `SiteState` on the others.
  `MishkaCmsCore.Runtime.PageLanguageBackfill` runs before it at boot, so a page given a group
  there is read with it. Only the fields an edition carries are read, never a template. A load
  error is logged and returned as `{:error, reason}`, as in `load_sites/0`.
  """
  @spec load_page_editions() :: :ok | {:error, term()}
  def load_page_editions do
    query =
      MishkaCmsCore.Runtime.Page
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> Ash.Query.select([:id, :site_id, :language_group_id, :path, :language, :extra])

    count = Ash.count!(query, authorize?: false)

    if count == 0 do
      :ok
    else
      {batch_size, chunk_size} = get_optimal_batch_config(count)

      query
      |> Ash.stream!(batch_size: batch_size, authorize?: false)
      |> Stream.chunk_every(chunk_size)
      |> Stream.each(&SiteState.save_page_editions/1)
      |> Stream.run()

      :ok
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading page editions: #{inspect(error)}")
      {:error, error}
  end

  @doc """
  Reads every site's published head code entries into `SiteState`'s head code index, parsed: what
  `MishkaCmsCore.Runtime.HeadCodes` draws in a public page's head and adds to its policy without a
  query.

  Part of `load_sites/0`, so it runs at boot and whenever `SiteState` restarts; from there on every
  write keeps the index itself (`MishkaCmsCore.Runtime.Resources.Notifiers.HeadCodes`). Streamed in
  batches, as the sites are. A load error is logged and returned as `{:error, reason}`, as in `load_sites/0`.
  """
  @spec load_head_codes() :: :ok | {:error, term()}
  def load_head_codes do
    MishkaCmsCore.Runtime.HeadCode
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(published == true)
    |> Ash.stream!(batch_size: 500, authorize?: false)
    |> Stream.chunk_every(500)
    |> Stream.each(&SiteState.save_head_codes/1)
    |> Stream.run()
  rescue
    error ->
      Logger.error("[BootHandler] Error loading head code: #{inspect(error)}")
      {:error, error}
  end

  @doc """
  Builds one routing-metadata row for `WebRunTimeMetaDataState` from a Page/Layout/ErrorPage
  record (its `:site` must be loaded). `section` is the row kind — `"Page"`, `"Layout"`, or
  `"ErrorPage"`. Shared by the boot passes and `load_web_metadata/0`.

  ## Examples

      web_metadata_row(page, "Page")
      #=> %{id: page.id, site: "example", path: "/about", title: "About", ...}
  """
  def web_metadata_row(record, section) do
    %{
      id: record.id,
      site: (record.site && record.site.name) || "Global",
      path: record.path,
      title: record.name,
      created_at: record.updated_at,
      section: section,
      priority: record.priority,
      # ONLY A PAGE IS AN EDITION OF ANYTHING, and not even every page. A layout and an error page
      # carry no language; neither does a page built from components that read the captured one —
      # see `MishkaCmsCore.Runtime.PageProvision.serves_all_languages?/1`. `nil` reaches
      # `WebRunTimeMetaDataState`'s `edition?/2` as "answers whichever language the URL captured",
      # which is what all three want.
      language: MishkaCmsCore.Runtime.PageProvision.routing_language(record),
      record: MishkaCmsCore.Runtime.Seo.record_of(Map.get(record, :extra))
    }
  end

  @doc """
  Repopulates `WebRunTimeMetaDataState`'s routing rows from the DB — the crash/boot self-heal path
  reused by `WebRunTimeMetaDataState.handle_continue/2`.

  Streams active Page/Layout/ErrorPage rows in tuned batches and upserts ONLY their routing
  metadata (id/site/path/title/section/priority) via `save_batch/1` — it never writes templates or
  recompiles modules (that stays in the boot passes). A DB error is logged and returned rather than
  raised: this runs once per (re)start, not on the hot path, so a transient outage must not
  crash-loop the owner.

  ## Examples

      # after a WebRunTimeMetaDataState crash wiped the routing tables, or at boot
      BootHandler.load_web_metadata()
      #=> :ok
  """
  @spec load_web_metadata() :: :ok | {:error, term()}
  def load_web_metadata do
    # BEFORE THE ROUTING ROWS ARE BUILT FROM THEM, because the mark is what decides the `language`
    # each row is stored with — see `MishkaCmsCore.Runtime.PageProvision.routing_language/1`. A
    # site provisioned before extensions carried the mark would otherwise boot with `/ar/blog`
    # answering nothing until it was provisioned again. It is a no-op on the second boot and every
    # boot after it.
    said_backfill(
      MishkaCmsCore.Runtime.PageLanguageBackfill.mark_extension_pages(),
      "extension pages marked all-language"
    )

    said_backfill(
      MishkaCmsCore.Runtime.PageLanguageBackfill.unmark_single_language_pages(),
      "pages with no :lang in their path no longer marked all-language"
    )

    stream_metadata(MishkaCmsCore.Runtime.Page, "Page")
    stream_metadata(MishkaCmsCore.Runtime.Layout, "Layout")
    stream_metadata(MishkaCmsCore.Runtime.ErrorPage, "ErrorPage")
    :ok
  rescue
    error ->
      Logger.error("[BootHandler] Error loading web metadata: #{inspect(error)}")
      {:error, error}
  end

  defp stream_metadata(resource, section) do
    query =
      resource
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> Ash.Query.load([:site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    count = Ash.count!(query, authorize?: false)

    if count == 0 do
      :ok
    else
      {batch_size, chunk_size} = get_optimal_batch_config(count)

      query
      |> Ash.stream!(batch_size: batch_size, authorize?: false)
      |> Stream.chunk_every(chunk_size)
      |> Stream.each(fn chunk ->
        WebRunTimeMetaDataState.save_batch(Enum.map(chunk, &web_metadata_row(&1, section)))
      end)
      |> Stream.run()

      :ok
    end
  end

  defp said_backfill({:ok, 0}, _what), do: :ok
  defp said_backfill({:ok, count}, what), do: Logger.info("[BootHandler] #{count} #{what}")

  defp said_backfill({:error, reason}, _what),
    do: Logger.error("[BootHandler] language scope backfill: #{inspect(reason)}")

  @doc """
  Maps one `Task.async_stream` element from a boot compile pass to a compile outcome.

  Every pass runs with `on_timeout: :kill_task`, so an item that exceeds the pass timeout arrives
  here as `{:exit, :timeout}` (never a raised crash) — this keeps one pathological template from
  aborting the whole boot. A successful item is either `nil` (compiled cleanly, nothing to report)
  or an `{:error, _}` tuple for a broken-but-skipped item.

  ## Examples

      classify_compile_stream_result({:ok, nil})
      #=> nil

      classify_compile_stream_result({:ok, {:error, :not_found}})
      #=> {:error, :not_found}

      classify_compile_stream_result({:exit, :timeout})
      #=> {:compilation_exit, :timeout}
  """
  @spec classify_compile_stream_result({:ok, term()} | {:exit, term()}) :: term()
  def classify_compile_stream_result({:ok, nil}), do: nil
  def classify_compile_stream_result({:ok, error_tuple}), do: error_tuple
  def classify_compile_stream_result({:exit, reason}), do: {:compilation_exit, reason}

  @doc """
  Recompiles every active dependent part of a single site — the per-site
  counterpart to the boot passes. Writes templates + routing for active records,
  compiles the precompiled modules, and rebuilds the site's CSS/JS bundle and its
  sitemap. Used by the Site runtime worker on activate / unarchive / rename.
  """
  def compile_site(site_id, site_name) do
    MishkaInstaller.Event.Hook.call(
      "runtime:boot:before_compile_site",
      %{site_id: site_id, site_name: site_name},
      return: false
    )

    compile_components(site_id)
    compile_layouts(site_id)
    compile_error_pages(site_id)
    compile_pages(site_id)
    load_stylesheets(site_id)
    create_js_hooks_template(site_id)

    site_name |> asset_job(site_id, "asset") |> Oban.insert()
    site_name |> asset_job(site_id, "sitemap") |> Oban.insert()

    MishkaInstaller.Event.Hook.call(
      "runtime:boot:after_compile_site",
      %{site_id: site_id, site_name: site_name},
      return: false
    )

    :ok
  end

  # Scopes a boot pass to one site. `nil` keeps the all-sites boot behaviour;
  # a site_id restricts to that site's own (non-global) records.
  defp maybe_filter_site(query, nil), do: query
  defp maybe_filter_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp prepare_error_page(err) do
    err
    |> build_error_template_content()
    |> then(&create_template_file(err.site && err.site.name, "error", err.name, &1))

    WebRunTimeMetaDataState.save(web_metadata_row(err, "ErrorPage"))
    precompile(err, err.error_module)
  end

  defp prepare_layout(layout) do
    create_template_file(
      layout.site && layout.site.name,
      "layout",
      layout.name,
      build_resource_class_content(layout)
    )

    WebRunTimeMetaDataState.save(web_metadata_row(layout, "Layout"))
    precompile(layout, layout.layout_module)
  end

  defp prepare_page(page) do
    create_template_file(
      page.site && page.site.name,
      "page",
      page.name,
      build_resource_class_content(page)
    )

    WebRunTimeMetaDataState.save(web_metadata_row(page, "Page"))
    precompile(page, page.page_module)
  end

  # Records that ask to be compiled at boot are built now; the rest wait for their first render.
  defp precompile(%{precompile: true} = record, module) do
    case ModuleCompilerHandler.boot_compile_or_return_module(
           {module, record},
           record.path,
           record.site && record.site.name,
           record.site && record.site.id
         ) do
      {:ok, _module} -> nil
      {:error, reason} -> {record.id, reason}
    end
  end

  defp precompile(_record, _module), do: nil

  # A stylesheet's or JS hook's `.template` file, written so Tailwind finds the classes it names.
  defp write_content_template(record, kind) do
    create_template_file(record.site && record.site.name, kind, record.name, record.content)
    nil
  end

  defp template_exit({:ok, nil}, _tag), do: nil
  defp template_exit({:exit, reason}, tag), do: {tag, reason}

  # Streams `query` in chunks sized for `count` rows, runs `fun` on each row in a task, and returns
  # what `classify` makes of every task result that is not `nil`.
  defp in_tasks(query, count, fun, classify) do
    {batch_size, chunk_size} = get_optimal_batch_config(count)

    query
    |> Ash.stream!(batch_size: batch_size, authorize?: false)
    |> Stream.chunk_every(chunk_size)
    |> Stream.flat_map(&run_chunk(&1, fun, classify))
    |> Enum.to_list()
  end

  defp run_chunk(chunk, fun, classify) do
    chunk
    |> Task.async_stream(fun,
      max_concurrency: System.schedulers_online(),
      ordered: false,
      timeout: :timer.minutes(5),
      on_timeout: :kill_task
    )
    |> Enum.map(classify)
    |> Enum.reject(&is_nil/1)
  end

  defp compile_error_pages(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.ErrorPage
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:error_module, :site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    error_page_count = Ash.count!(query, authorize?: false)

    if error_page_count == 0 do
      :ok
    else
      failed_compilations =
        in_tasks(
          query,
          error_page_count,
          &prepare_error_page/1,
          &classify_compile_stream_result/1
        )

      if failed_compilations == [] do
        Logger.info("[BootHandler] All #{error_page_count} error pages compiled successfully")
        :ok
      else
        Logger.warning(
          "[BootHandler] Skipped #{length(failed_compilations)} broken error page(s) — fix and re-save to recompile"
        )

        :ok
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading error pages: #{inspect(error)}")
      {:error, error}
  end

  @doc false
  # Writes a template file for every ACTIVE component, remembers its name in
  # `SiteState`, and compiles a module for the PRECOMPILED ones. Used at boot and
  # by `RuntimeOrchestrator` after a bulk install.
  #
  # The two halves are deliberately independent. The template file is what
  # `CssClosure` walks and what Tailwind scans, so it is written for every active
  # component whether or not a module is ever built — otherwise a component
  # reached only at render time would come up unstyled. The module is what a
  # render calls, and a non-precompiled one is built by the first render that
  # needs it — the page or layout drawing it builds what it reaches before it draws
  # (`MishkaCmsCore.Runtime.ComponentPrefetch`), and
  # `MishkaCmsCore.Runtime.LiveViewHelpers.component/1` builds anything else.
  def compile_components(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.Component
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:component_module, :site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    components_count = Ash.count!(query, authorize?: false)

    if components_count == 0 do
      :ok
    else
      failed_compilations =
        in_tasks(query, components_count, &prepare_component/1, &classify_compile_stream_result/1)

      if failed_compilations == [] do
        Logger.info("[BootHandler] All #{components_count} active components prepared")
        :ok
      else
        Logger.warning(
          "[BootHandler] Skipped #{length(failed_compilations)} broken component(s) — fix and re-save to recompile"
        )

        :ok
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading components: #{inspect(error)}")
      {:error, error}
  end

  defp prepare_component(component) do
    # Aggregate every field that may contain Tailwind class
    # strings — template, body, helpers' code, and clauses
    # buried in `extra`. Tailwind regex-scans the file for
    # class-shaped tokens, so syntax doesn't have to match.
    create_template_file(
      component.site && component.site.name,
      "component",
      component.name,
      build_component_class_content(component)
    )

    SiteState.put_component(component.site_id, component.name)

    boot_compile_component(component, component.precompile)
  end

  defp boot_compile_component(component, true) do
    result =
      ModuleCompilerHandler.boot_compile_or_return_module(
        {component.component_module, component},
        component.name,
        nil,
        component.site && component.site.id
      )

    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      "runtime:bulk_compile",
      {:bulk_compile, %{kind: :component, name: component.name, ok?: match?({:ok, _}, result)}}
    )

    case result do
      {:ok, _module} -> nil
      {:error, reason} -> {component.id, reason}
    end
  end

  # Lazy, and an unset flag reads as lazy: the component contributes its template and nothing more,
  # and the first render that names it builds the module.
  defp boot_compile_component(_component, _lazy), do: nil

  defp compile_layouts(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.Layout
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:layout_module, :site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    layouts_count = Ash.count!(query, authorize?: false)

    if layouts_count == 0 do
      :ok
    else
      failed_compilations =
        in_tasks(query, layouts_count, &prepare_layout/1, &classify_compile_stream_result/1)

      if failed_compilations == [] do
        Logger.info("[BootHandler] All #{layouts_count} layouts compiled successfully")
        :ok
      else
        Logger.warning(
          "[BootHandler] Skipped #{length(failed_compilations)} broken layout(s) — fix and re-save to recompile"
        )

        :ok
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading layouts: #{inspect(error)}")
      {:error, error}
  end

  # Add these placeholder functions for now
  defp compile_pages(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.Page
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:page_module, :site, :loaded_layout])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    pages_count = Ash.count!(query, authorize?: false)

    if pages_count == 0 do
      :ok
    else
      failed_compilations =
        in_tasks(query, pages_count, &prepare_page/1, &classify_compile_stream_result/1)

      if failed_compilations == [] do
        Logger.info("[BootHandler] All #{pages_count} pages compiled successfully")
        :ok
      else
        Logger.warning(
          "[BootHandler] Skipped #{length(failed_compilations)} broken page(s) — fix and re-save to recompile"
        )

        :ok
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading pages: #{inspect(error)}")
      {:error, error}
  end

  @doc """
  Boot-time pass for `Runtime.Stylesheet` rows.

  CSS content lives in the DB and is inlined at compile time by
  `TailwindCompiler.read_global_stylesheets/0` and `read_site_stylesheets/1`.
  This pass:

    1. Streams every active stylesheet row (global + per-site).
    2. Writes the CSS content to a `.template` file under
       `priv/static/temp/runtime/<site>/stylesheet/<name>.template`.
       Tailwind scans those files via `@source` directives, so any
       utility-class references inside the CSS (e.g. `@apply bg-primary-light`,
       or class names mentioned in comments) get picked up. Without this
       step, classes only present in stylesheet content would be missing
       from the compiled CSS.
    3. Logs the count.

  This runs in parallel with `compile_components`, so total boot time is
  unchanged.
  """
  def load_stylesheets(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.Stylesheet
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    count = Ash.count!(query, authorize?: false)

    if count == 0 do
      :ok
    else
      failed =
        in_tasks(
          query,
          count,
          &write_content_template(&1, "stylesheet"),
          &template_exit(&1, :stylesheet_template_exit)
        )

      if failed == [] do
        Logger.info("[BootHandler] All #{count} stylesheets loaded successfully")
        :ok
      else
        Logger.error("[BootHandler] Failed to load #{length(failed)} stylesheets")
        {:error, {:stylesheet_load_failed, failed}}
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading stylesheets: #{inspect(error)}")
      {:error, error}
  end

  @doc """
  Processes JavaScript hooks and creates template files for CSS class extraction.

  This function handles Phoenix LiveView JavaScript hooks by creating template files
  that allow the Tailwind compiler to discover CSS classes used within the JavaScript
  code. This ensures that styles referenced in JS hooks are included in the compiled CSS.

  ## Return Values

  * `:ok` - All JS hooks processed successfully
  * `{:error, reason}` - Processing failed with error details
  """
  def create_js_hooks_template(site_id \\ nil) do
    query =
      MishkaCmsCore.Runtime.JsHook
      |> Ash.Query.for_read(:read_any)
      |> Ash.Query.filter(active == true)
      |> maybe_filter_site(site_id)
      |> Ash.Query.load([:site])
      |> Ash.Query.sort(priority: :desc, inserted_at: :asc)

    js_hooks_count = Ash.count!(query, authorize?: false)

    if js_hooks_count == 0 do
      :ok
    else
      failed_compilations =
        in_tasks(
          query,
          js_hooks_count,
          &write_content_template(&1, "js_hook"),
          &template_exit(&1, :js_hook_creation_exit)
        )

      if failed_compilations == [] do
        Logger.info("[BootHandler] All #{js_hooks_count} JS hooks processed successfully")
        :ok
      else
        Logger.error("[BootHandler] Failed to process #{length(failed_compilations)} JS hooks")
        {:error, {:js_hook_processing_failed, failed_compilations}}
      end
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error loading JS hooks: #{inspect(error)}")
      {:error, error}
  end

  @doc """
  Creates background jobs for asset compilation across all active sites.

  This function schedules Oban jobs to compile CSS and JavaScript assets for all
  active sites in the system. It provides a scalable approach to asset generation
  by distributing the work across background workers, preventing boot process delays.

  ## Parameters

  * `type` - String indicating the asset type to compile (defaults to "asset")
    * `"asset"` - Standard asset compilation (CSS, JS)
    * `"css"` - CSS-only compilation
    * `"js"` - JavaScript-only compilation
    * `"sitemap"` - the site's sitemap (`MishkaCmsCore.Runtime.Compilers.SitemapCompiler`)

  ## Return Values

  * `:ok` - Compilation jobs successfully created
  * `{:error, reason}` - Job creation failed with error details

  ## Job Creation Process

  1. **Site Discovery**: Queries all active sites from SiteState
  2. **Batch Processing**: Processes sites in optimal chunks for job creation
  3. **Job Scheduling**: Creates Oban jobs for each site's asset compilation
  4. **Queue Management**: Distributes jobs across available worker queues

  ## Examples

      # Create standard asset compilation jobs
      :ok = BootHandler.create_assets_compilation_jobs()

      # Create CSS-only compilation jobs
      :ok = BootHandler.create_assets_compilation_jobs("css")

      # Handle job creation failures
      case BootHandler.create_assets_compilation_jobs("js") do
        :ok ->
          Logger.info("JavaScript compilation jobs scheduled")

        {:error, reason} ->
          Logger.error("Failed to schedule JS jobs: \#{inspect(reason)}")
      end

  ## Job Configuration

      # Each job is configured with:
      %{
        resource: "MishkaCmsCore.Runtime.Handlers.BootHandler",
        action: "boot_handler",
        # `nil` on a node that does not serve the site
        boot_id: BootHandler.boot_id(),
        data: %{site_name: "example_site", site_id: "<uuid>", type: "asset"}
      }

  ## Worker Integration

      # Jobs are processed by RuntimeCompilerWorker
      # Worker handles actual asset compilation using:
      # - TailwindCompiler for CSS generation
      # - JavaScript bundling and minification
      # - Asset optimization and compression
  """
  def create_assets_compilation_jobs(type \\ "asset") do
    sites_count = SiteState.count()

    if sites_count == 0 do
      :ok
    else
      {_batch_size, chunk_size} = get_optimal_batch_config(sites_count)

      SiteState.stream(%{active: true})
      |> Stream.chunk_every(chunk_size)
      |> Stream.each(&insert_asset_jobs(&1, type))
      |> Stream.run()

      Logger.info("[BootHandler] Compilation jobs created for active sites")
      :ok
    end
  rescue
    error ->
      Logger.error("[BootHandler] Error creating compilation jobs: #{inspect(error)}")
      {:error, error}
  end

  defp insert_asset_jobs(sites, type) do
    Enum.each(sites, fn site ->
      site.name
      |> asset_job(site.id, type, priority: site_priority_to_oban(site.priority))
      |> Oban.insert()
    end)
  end

  @doc """
  Builds every open site's sitemap into THIS node's `AssetsState` — the boot counterpart of the
  site's `"sitemap"` job (see `MishkaCmsCore.Runtime.Compilers.SitemapCompiler`).

  Two sites at a time, whatever the node's size, so a node booting with many sites reads their rows
  a couple at a time instead of all at once. Each is built in its own task under
  `MishkaCmsCore.Runtime.TaskSupervisor`, unlinked, so a site whose build raises or runs past a
  minute is left without one and the rest are still built. The first request for it enqueues its
  job.

  ## Return Values

  * `:ok` - Every open site's sitemap is stored
  * `{:error, {:sitemaps_failed, failed}}` - One entry per site not built: `{:ok, {name, {:error,
    reason}}}`, or `{:exit, {name, reason}}` for a build that raised or timed out
  """
  @spec build_sitemaps() :: :ok | {:error, {:sitemaps_failed, [term()]}}
  def build_sitemaps do
    names = Enum.map(SiteState.stream(%{active: true}), & &1.name)

    MishkaCmsCore.Runtime.TaskSupervisor
    |> Task.Supervisor.async_stream_nolink(
      names,
      &{&1, SitemapCompiler.compile_and_store(&1)},
      max_concurrency: 2,
      ordered: false,
      timeout: :timer.minutes(1),
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
    |> Enum.reject(&match?({:ok, {_name, {:ok, _sitemap}}}, &1))
    |> case do
      [] ->
        Logger.info("[BootHandler] Sitemaps built for active sites")
        :ok

      failed ->
        Logger.warning("[BootHandler] Sitemaps not built: #{inspect(failed)}")
        {:error, {:sitemaps_failed, failed}}
    end
  end

  # Per-site asset (css/js/sitemap) build job: unique + debounced (3s `schedule_in` coalesces a
  # burst, each insert moving a pending one later; `replace: []` leaves it where it is instead, and
  # `states:` widens which jobs already there count). `site_id` lives in `data` so the Oban→PubSub
  # bridge broadcasts on the per-site topic, letting that site's admins see the rebuild live.
  # `boot_id` names the serving instance that inserted it, which is the one `RuntimeCompilerWorker`
  # builds it on, and is part of the unique args, so a job one instance inserts never merges into
  # another's. A standalone node's names none, so a serving node builds it rather than waiting out
  # the worker's claim window for a node that runs no queue (`oban_config/1`).
  # `Oban.insert/1` (not insert_all) is required for uniqueness on the Basic engine.
  @doc false
  def asset_job(site_name, site_id, type, opts \\ []) do
    rules = job_rules(type)

    Oban.Job.new(
      %{
        resource: "MishkaCmsCore.Runtime.Handlers.BootHandler",
        action: "boot_handler",
        boot_id: if(serving?(), do: boot_id()),
        data: %{site_name: site_name, site_id: site_id, type: type}
      },
      queue: rules.queue,
      priority: Keyword.get(opts, :priority, 1),
      max_attempts: rules.max_attempts,
      worker: MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker,
      meta: MishkaCmsCore.Agent.Receipts.job_meta(),
      schedule_in: 3,
      unique: [
        period: rules.period,
        fields: [:worker, :args],
        states: Keyword.get(opts, :states, rules.states)
      ],
      replace: Keyword.get(opts, :replace, rules.replace)
    )
  end

  # A SITEMAP READS EVERY ROW OF ITS SITE, so it has a queue of its own, where a large site's build
  # holds up no stylesheet an editor is waiting on, and one job per site however long it has been
  # waiting: a build that failed and waits to retry is pending too, brought forward by a change
  # rather than joined by another, and given up after three tries.
  defp job_rules("sitemap") do
    %{
      queue: :sitemaps,
      max_attempts: 3,
      period: :infinity,
      states: [:available, :scheduled, :retryable],
      replace: [scheduled: [:scheduled_at], retryable: [:scheduled_at]]
    }
  end

  defp job_rules(_asset) do
    %{
      queue: :assets,
      max_attempts: 20,
      period: 120,
      states: [:available, :scheduled],
      replace: [scheduled: [:scheduled_at]]
    }
  end

  @doc """
  Determines optimal batch and chunk sizes based on dataset size for performance tuning.

  This function provides adaptive batch configuration that scales with the number of items
  being processed. It optimizes memory usage and processing time by selecting appropriate
  batch sizes for different dataset volumes.

  ## Parameters

  * `site_count` - Integer representing the total number of items to process

  ## Return Value

  Returns a tuple `{batch_size, chunk_size}` where:
  * `batch_size` - Number of items to load from database in each query
  * `chunk_size` - Number of items to process together in parallel tasks

  ## Scaling Strategy

  * **≤ 1,000 items**: `{1_000, 250}` - Small datasets, conservative batching
  * **≤ 5,000 items**: `{2_000, 500}` - Medium datasets, moderate batching
  * **≤ 20,000 items**: `{5_000, 1_000}` - Large datasets, aggressive batching
  * **≤ 100,000 items**: `{10_000, 2_000}` - Very large datasets, high-volume batching
  * **> 100,000 items**: `{20_000, 5_000}` - Massive datasets, maximum batching

  ## Examples

      # Small site configuration
      {batch_size, chunk_size} = BootHandler.get_optimal_batch_config(500)
      # Returns: {1_000, 250}

      # Large enterprise configuration
      {batch_size, chunk_size} = BootHandler.get_optimal_batch_config(50_000)
      # Returns: {10_000, 2_000}

  ## Performance Considerations

  * **Memory Usage**: Larger batch sizes use more memory but reduce database roundtrips
  * **Concurrency**: Smaller chunk sizes enable better parallelization
  * **Database Load**: Batch sizes balance query efficiency with resource usage
  * **System Resources**: Configuration adapts to available CPU cores and memory
  """
  def get_optimal_batch_config(site_count) do
    cond do
      site_count <= 1_000 ->
        {1_000, 250}

      site_count <= 5_000 ->
        {2_000, 500}

      site_count <= 20_000 ->
        {5_000, 1_000}

      site_count <= 100_000 ->
        {10_000, 2_000}

      true ->
        # For very large datasets, use larger batches
        {20_000, 5_000}
    end
  end

  @doc """
  Maps a site priority value to an Oban job priority (0–9, lower = higher priority).

  Site priorities are positive integers where higher values mean more important.
  Oban priorities are 0–9 where 0 is the most important.

  ## Mapping

  * Site priority >= 100 → Oban 0 (highest)
  * Site priority >= 50  → Oban 1
  * Site priority >= 20  → Oban 2
  * Site priority >= 10  → Oban 3
  * Site priority >= 5   → Oban 4
  * Site priority >= 1   → Oban 5
  * Everything else      → Oban 6
  """
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 100, do: 0
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 50, do: 1
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 20, do: 2
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 10, do: 3
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 5, do: 4
  def site_priority_to_oban(priority) when is_integer(priority) and priority >= 1, do: 5
  def site_priority_to_oban(_), do: 6

  @doc """
  Creates a template file in the appropriate directory structure for CSS compilation.

  This function organizes template files by site and type, creating the necessary
  directory structure and writing template content to disk. The files are used
  by the Tailwind compiler to scan for CSS classes during asset generation.

  ## Parameters

  * `site_name` - String name of the site (nil becomes "__global__")
  * `type` - String indicating template type ("page", "layout", "component", etc.)
  * `name` - String name of the template (will be slugified for filename)
  * `content` - String content of the template

  ## Directory Structure

  Templates are organized in the following structure:
  ```
  priv/static/temp/runtime/
  ├── site_name/
  │   ├── page/
  │   ├── layout/
  │   ├── component/
  │   ├── error/
  │   └── js_hook/
  └── __global__/
      └── ...
  ```
  """
  # sobelow_skip ["Traversal.FileModule"]
  # The file name is slugified; the folder is the priv temp dir, the site's name, which only a master
  # admin can set, and a type label the boot code or compiler worker passes.
  def create_template_file(site_name, type, name, content) do
    site_name = if is_nil(site_name), do: "__global__", else: site_name
    dir_path = Helpers.static_temp_dir(["runtime", site_name, type])

    _ = File.mkdir_p!(dir_path)

    file_path = Path.join(dir_path, "#{InternalName.slug(name)}.template")
    File.write!(file_path, content)
  end

  @doc """
  Deletes a template file from the organized directory structure.

  This function removes template files that are no longer needed, such as when
  pages, components, or layouts are deleted from the CMS. It helps maintain
  a clean template directory and prevents stale CSS classes from being included
  in compiled assets.

  ## Parameters

  * `site_name` - String name of the site (nil becomes `__global__`)
  * `type` - String indicating template type (`page`, `layout`, `component`, etc.)
  * `name` - String name of the template to delete (will be slugified)

  ## Return Value

  * `:ok` - File successfully deleted or didn't exist
  * `{:error, reason}` - File deletion failed

  ## File Safety

  This function is safe to call multiple times or on non-existent files.
  It will not raise exceptions for missing files, making it suitable for
  cleanup operations where the file state is uncertain.
  """
  # sobelow_skip ["Traversal.FileModule"]
  # The same path `create_template_file/4` builds: a slugified name in the site's folder of a type.
  def delete_template_file(site_name, type, name) do
    site_name = if is_nil(site_name), do: "__global__", else: site_name
    dir_path = Helpers.static_temp_dir(["runtime", site_name, type])

    file_path = Path.join(dir_path, "#{InternalName.slug(name)}.template")
    File.rm(file_path)
  end

  @doc """
  Builds comprehensive template content for error pages by aggregating all related templates.

  This function constructs the complete template content for error pages by combining
  the error page templates with their associated layouts. This ensures that Tailwind
  CSS compilation captures all classes used across the entire error page rendering chain.

  ## Parameters

  * `err` - Error page struct containing error page data and associated layouts

  ## Return Value

  * `binary()` - Combined template content as a single string

  ## Template Aggregation Process

  1. **Root Layout Template**: Includes the base layout template
  2. **Error Page Templates**: Adds all error page template variants
  3. **Associated Layouts**: Includes templates from nested layout structures
  4. **Content Filtering**: Removes nil/empty templates and combines valid content

  ## Template Structure Processing

  The function handles nested template structures and extracts content from:
  * Direct template strings
  * Nested layout template references
  * Complex error page hierarchies
  * Multiple error page variants per error configuration
  """
  def build_error_template_content(err) do
    err = MishkaCmsCore.Runtime.Helpers.atomize_keys(err)
    helpers_blob = helpers_to_text(Map.get(err, :helpers, []))

    # THE LIST IS ATOMIZED ON ITS OWN. A record read at boot is a struct, which `atomize_keys/1`
    # leaves as it is, and a status's `layout` is a plain map stored as JSON: its key stays
    # "template", and the layout's classes would be left out of the site's stylesheet.
    err.error_pages
    |> MishkaCmsCore.Runtime.Helpers.atomize_keys()
    |> Enum.flat_map(fn error_page ->
      [error_page.template, get_in(error_page, [:layout, :template])]
    end)
    |> then(&[err.root_layout_template, helpers_blob | &1])
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n\n")
  end

  @doc """
  Aggregates every class-bearing field of a Component into one blob for
  Tailwind to scan: `template`, `body`, helper code, the templates
  + bodies of multi-clause variants stored in `extra.clauses`, and the content
  an author places with it — its `examples` and the `extra.furnishing` it
  arrives with, which the content editor offers as ready blocks.

  It ends with the attribute lines the CSS closure reads to follow a component named through an
  attribute — `MishkaCmsCore.Runtime.Compilers.CssClosure.attribute_marks/1`.
  """
  def build_component_class_content(component) do
    extra = field(component, :extra) || %{}

    clauses_blob =
      case field(extra, :clauses) do
        list when is_list(list) ->
          list
          |> Enum.flat_map(fn clause -> [field(clause, :template), field(clause, :body)] end)
          |> Enum.filter(&is_binary/1)
          |> Enum.join("\n\n")

        _ ->
          ""
      end

    [
      field(component, :template),
      field(component, :body),
      helpers_to_text(field(component, :helpers)),
      clauses_blob,
      placed_to_text(field(component, :examples), field(extra, :furnishing)),
      defaults_to_text(field(component, :attrs)),
      defaults_to_text(field(component, :slots)),
      MishkaCmsCore.Runtime.Compilers.CssClosure.attribute_marks(component)
    ]
    |> Enum.filter(fn s -> is_binary(s) and s != "" end)
    |> Enum.join("\n\n")
  end

  @doc """
  Aggregate template + helper code for Page/Layout resources. Tailwind
  scans the result, so unparsed Elixir snippets are fine.

  It is the COMPILED template, not the stored one. A page carrying a form compiles with the
  confirmation region in front of it
  (`MishkaCmsCore.Runtime.Compilers.LiveViewCompiler.confirmable/2`), and a class that only ever
  exists after this file is written gets no rule — the visitor read the success message as bare
  unstyled body text with no box, no padding and no centring.
  """
  def build_resource_class_content(resource) do
    [
      resource
      |> field(:template)
      |> MishkaCmsCore.Runtime.Compilers.LiveViewCompiler.confirmable(),
      helpers_to_text(field(resource, :helpers))
    ]
    |> Enum.filter(fn s -> is_binary(s) and s != "" end)
    |> Enum.join("\n\n")
  end

  # AN ATTRIBUTE'S DEFAULT IS THE ONE CLASS NO CALL SITE EVER WRITES DOWN.
  #
  #     attr :font_weight, :string, default: "font-normal"   # in `attrs`
  #     <p class={[@font_weight]}>                           # in `template`
  #
  # Tailwind matches class-shaped TEXT; it cannot follow `@font_weight` to its default. Set the
  # attribute at a call site and the value is written literally in the PAGE's template, which is
  # scanned — so an override has always worked. Leave it alone and the default renders with no rule
  # at all, which is why `font-normal` and `leading-5` were missing from every site's stylesheet
  # while every colour and size an author had chosen was present.
  #
  # DEFAULTS ONLY, never the `values` list beside them. An author who picks a value writes it at the
  # call site; generating rules for every option of every reachable component would put the whole
  # kit's variants back into the bundle this work exists to shrink.
  defp defaults_to_text(entries) when is_list(entries) do
    entries
    |> Enum.map(fn entry -> entry |> field(:opts) |> field(:default) end)
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
    |> Enum.join(" ")
  end

  defp defaults_to_text(_entries), do: ""

  # Boot reads Ash structs; the compile worker reads the same record decoded from an Oban job, where
  # every key is a string. Both call the two builders above, so both key shapes are read here.
  defp field(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, "#{key}")
  defp field(_map, _key), do: nil

  defp helpers_to_text(helpers) when is_list(helpers) do
    helpers
    |> Enum.map(&field(&1, :code))
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.join("\n\n")
  end

  defp helpers_to_text(_), do: ""

  # What the content editor places with a component: its examples, and the body and slot entries of
  # the furnishing it arrives with — HTML carrying classes of its own, which a page drawing that
  # content needs as much as the component's.
  defp placed_to_text(examples, furnishing) do
    slots =
      case field(furnishing, :slots) do
        list when is_list(list) -> Enum.map(list, &field(&1, :body))
        _none -> []
      end

    [field(furnishing, :body) | slots]
    |> Enum.concat(List.wrap(examples))
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n\n")
  end
end
