# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.States.SiteState do
  @moduledoc """
  High-performance ETS-based state manager for multi-site configuration and lookup.

  Manages runtime site data with optimized storage and retrieval using multiple ETS
  indexes for different access patterns. Designed for multi-tenant applications
  requiring fast site resolution, priority-based ordering, and efficient
  site management operations.

  ## Architecture

  Uses a multi-table ETS architecture with specialized indexes:
  - **Main Table**: Primary storage with complete site data
  - **Host Index**: O(1) lookups by hostname for request routing
  - **Name Index**: O(1) lookups by site name for administration
  - **Origins Index**: O(1) lookup of whether a site allows a CORS origin — see `allows_origin?/2`
  - **Page Editions Index**: the live editions of each page group, so a page names its other
    languages without a query — see `page_editions/2`
  - **Head Codes Index**: each site's published head code entries, already parsed, so a public
    page's head and its policy read no query — see `head_codes/1`
  - **Conflict Detection**: Automatic hostname and name uniqueness validation

  ## Data Structure

  Each site record contains:
  - `id`: Unique site identifier (UUID or database ID)
  - `name`: Human-readable site name for administration
  - `host`: Hostname for HTTP request routing
  - `priority`: Site priority for ordering (higher = more important)
  - `active`: Boolean flag for site availability
  - `master`: Boolean flag indicating if this is the master site

  ## Key Features

  - **O(1) Host Resolution**: Instant site lookup by hostname for routing
  - **Conflict Prevention**: Automatic hostname and name uniqueness validation
  - **Priority Ordering**: Site ranking and display ordering
  - **Active Status Management**: Site availability control
  - **Batch Operations**: Efficient bulk site loading
  - **Flexible Pagination**: Priority and name-based sorting options
  - **Memory Streaming**: Process large site lists without memory overhead
  - **Concurrent Access**: Read/write concurrency optimization

  ## Performance Characteristics

  - Host/name lookups: O(1)
  - Pagination queries: O(n log n) where n = total sites
  - Memory usage: ~150-200 bytes per site record
  - Concurrent reads: Fully optimized
  - Batch inserts: ~8x faster than individual saves

  ## Usage Examples

  ```elixir
  # Register a new site
  SiteState.save(%{
    id: "site_123",
    name: "My Blog",
    host: "myblog.com",
    priority: 90,
    active: true,
    master: false
  })

  # Fast host-based site resolution
  {:ok, site} = SiteState.get_by_host("myblog.com")

  # Administrative site lookup
  {:ok, site} = SiteState.get_by_name("My Blog")

  # Priority-ordered site listing
  %{data: sites, total: count} = SiteState.paginate(%{
    page: 1,
    limit: 20,
    active: true,
    sort: :priority,
    order: :desc
  })

  # Batch site loading for performance
  SiteState.save_batch([
    %{id: "site1", name: "Site One", host: "one.com", priority: 100, active: true, master: true},
    %{id: "site2", name: "Site Two", host: "two.com", priority: 80, active: true, master: false}
  ])

  # Memory-efficient site processing
  SiteState.stream(%{active: true})
  |> Stream.each(&process_site/1)
  |> Stream.run()
  ```

  ## Waiting for the first load

  `SiteState` creates its tables in its own `init` and fills them from the database right after,
  so until then the sites are not known: a host starts it after its dependency applications, and a
  process of an extension can run first. `loaded?/0` says whether the first load has run, and
  `get_active_sites/0` answers `[]` before it. A process that must read the sites at boot waits for
  `loaded?/0` instead of a guessed delay, e.g. a pass that sends itself again while it is false:

  ```elixir
  def handle_info(:pass, state) do
    if SiteState.loaded?(),
      do: count(SiteState.get_active_sites()),
      else: Process.send_after(self(), :pass, 1_000)

    {:noreply, state}
  end
  ```

  ## Request Routing Integration

  ```elixir
  # In a Phoenix plug or controller
  def resolve_site(conn, _opts) do
    host = get_req_header(conn, "host") |> List.first()
    
    case SiteState.get_by_host(host) do
      {:ok, site} when site.active ->
        assign(conn, :current_site, site)
      _ ->
        send_resp(conn, 404, "Site not found") |> halt()
    end
  end
  ```

  ## Integration Patterns

  - **Multi-tenant Routing**: Host-based tenant resolution
  - **Site Administration**: Management interface with priority ordering
  - **Load Balancing**: Priority-based request distribution
  - **Feature Flags**: Active/inactive site management
  - **Analytics**: Site performance and usage tracking
  - **CDN Configuration**: Host-based asset routing

  ## Production Considerations

  - Monitor site lookup performance and memory usage
  - Implement proper error handling for inactive sites
  - Use batch operations for initial site loading
  - Consider hostname validation at application boundaries
  - Implement audit logging for site configuration changes
  - Use streaming for large-scale site operations
  """
  use GenServer

  require Logger

  alias MishkaCmsCore.Runtime.Handlers.BootHandler
  alias MishkaCmsCore.Runtime.OriginValidator

  # ETS table names
  @main_table :mishka_sites
  @host_index :mishka_sites_host_index
  @name_index :mishka_sites_name_index
  # `{site_id, MapSet of OriginValidator.origin()}`: every CORS origin a site allows, worked out by
  # `OriginValidator.site_origins/1` whenever the site is written. One row per site, so a save
  # replaces the whole set in one insert and an origin the site no longer allows cannot outlive it.
  @allowed_origins_index :mishka_sites_allowed_origins_index

  # `{{site_id | nil, component name}}` for every ACTIVE component: what a site has, so a name an
  # author typed into content is checked against it as a string before a module name — an atom — is
  # ever made from it. Kept with the template files: `BootHandler.compile_components/1` writes both,
  # and `RuntimeCompilerWorker.apply_component_lifecycle/3` writes or drops both.
  @components_index :mishka_sites_components_index

  # `{{site_id, language_group_id, page_id}, %{path:, language:, extra:}}` for every ACTIVE,
  # unarchived page: the editions a page offers in its other languages, read by
  # `MishkaCmsCore.Runtime.PageEditions.editions/2` on every render with no query. One row per page,
  # so a write touches that page alone — its group's other rows, and the modules compiled from them,
  # are left as they are. Ordered, so a group is the range of keys its site and group begin, and
  # each read walks that range and nothing else. A page with no group yet is kept under its own id,
  # the group `MishkaCmsCore.Runtime.PageLanguageBackfill` gives it, so the backfill moves no row.
  @page_editions_index :mishka_sites_page_editions_index

  # `{{site_id, entry_id}, %{id:, name:, scope:, paths:, origins:, items:}}` for every published,
  # unarchived `MishkaCmsCore.Runtime.HeadCode`: what `MishkaCmsCore.Runtime.HeadCodes` draws in a
  # public page's head and adds to its policy. Parsed once, when the entry is written. Ordered, so a
  # site's entries are one range, in the order they were made (the ids are UUIDv7).
  @head_codes_index :mishka_sites_head_codes_index

  # Created once the first load has run, by the process that owns the tables, so it is gone with
  # them when that process stops and is made again after the next load. Holds no rows.
  @loaded_marker :mishka_sites_loaded

  @tables [
    @main_table,
    @host_index,
    @name_index,
    @allowed_origins_index,
    @components_index,
    @page_editions_index,
    @head_codes_index
  ]

  @pubsub MishkaCmsCore.PubSub

  # The three topics `MishkaCmsCore.Runtime.Site`'s `pub_sub` block publishes without a pkey segment.
  # `:update`, `:activate`, `:deactivate` and `:unarchive` all land on "site:updated"; `:destroy` and
  # `:permanent_destroy` on "site:destroyed"; `:create` publishes "site:created" alone.
  @site_topics ["site:created", "site:updated", "site:destroyed"]

  # The same three of `MishkaCmsCore.Runtime.Page`'s: every create, update, restore and unarchive
  # of a page, its master twins included, lands on "page:created" or "page:updated", and an archive
  # or a permanent delete on "page:destroyed".
  @page_topics ["page:created", "page:updated", "page:destroyed"]

  # The same three of `MishkaCmsCore.Runtime.HeadCode`'s.
  @head_code_topics ["head_code:created", "head_code:updated", "head_code:destroyed"]

  # What a page's edition carries: what `PageEditions.alternates/3` builds a URL from, and the
  # `extra` that says whether a pattern page answers every language.
  @edition_fields [:path, :language, :extra]

  # Record structure: {id, name, host, priority, active, master, mode, frontend_domain, allowed_origins}

  ####################################################################################
  ########################### (▰˘◡˘▰) Client API (▰˘◡˘▰) #############################
  ####################################################################################

  @doc """
  Starts the SiteState GenServer and creates the ETS tables.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Saves site data to the ETS tables.
  Returns :ok or {:error, :host_already_exists} / {:error, :name_already_exists}
  """
  def save(attrs) when is_map(attrs) do
    %{
      id: id,
      name: name,
      host: host,
      priority: priority,
      active: active,
      master: master,
      mode: mode,
      frontend_domain: frontend_domain,
      allowed_origins: allowed_origins
    } =
      attrs
      |> Map.put_new(:master, false)
      |> Map.update(:mode, :hybrid, &mode/1)
      |> Map.put_new(:frontend_domain, nil)
      |> Map.put_new(:allowed_origins, [])

    # Check for conflicts
    with :ok <- check_host_conflict(host, id),
         :ok <- check_name_conflict(name, id) do
      cleanup_old_indexes(id)

      # Before the host: a site a request can find already answers for its origins.
      :ets.insert(
        @allowed_origins_index,
        origins_record(id, host, frontend_domain, allowed_origins)
      )

      :ets.insert(
        @main_table,
        {id, name, host, priority, active, master, mode, frontend_domain, allowed_origins}
      )

      :ets.insert(@host_index, {host, id})
      :ets.insert(@name_index, {name, id})

      MishkaInstaller.Event.Hook.call("runtime:state:site:changed", %{op: :save, key: id},
        return: false
      )

      MishkaCmsCore.Runtime.SiteAvailability.changed(id)

      :ok
    end
  end

  @doc """
  Batch save multiple sites for better performance during boot.
  Skips conflict checking for speed - use only during initial load!
  """
  def save_batch(sites) when is_list(sites) do
    # Prepare all records
    main_records =
      Enum.map(sites, fn s ->
        {s.id, s.name, s.host, s.priority, s.active, Map.get(s, :master, false),
         mode(Map.get(s, :mode)), Map.get(s, :frontend_domain, nil),
         Map.get(s, :allowed_origins, [])}
      end)

    host_records = Enum.map(sites, fn s -> {s.host, s.id} end)
    name_records = Enum.map(sites, fn s -> {s.name, s.id} end)

    origins_records =
      Enum.map(sites, fn s ->
        origins_record(
          s.id,
          s.host,
          Map.get(s, :frontend_domain),
          Map.get(s, :allowed_origins, [])
        )
      end)

    # Batch insert
    :ets.insert(@allowed_origins_index, origins_records)
    :ets.insert(@main_table, main_records)
    :ets.insert(@host_index, host_records)
    :ets.insert(@name_index, name_records)
    :ok
  end

  @doc """
  Whether the site `site_id` allows `origin` for CORS, an origin as
  `MishkaCmsCore.Runtime.OriginValidator.request_origin/1` reads a request's `Origin` header. One
  ETS lookup: the origins a site allows are worked out by `OriginValidator.site_origins/1` when the
  site is saved, and dropped with it.

      {:ok, origin} = OriginValidator.request_origin("https://app.example.com")
      SiteState.allows_origin?(site.id, origin)  #=> true
  """
  @spec allows_origin?(term(), OriginValidator.origin()) :: boolean()
  def allows_origin?(site_id, origin) do
    case :ets.lookup(@allowed_origins_index, site_id) do
      [{^site_id, origins}] -> MapSet.member?(origins, origin)
      [] -> false
    end
  end

  @doc """
  High-performance lookup by host (O(1)).
  """
  def get_by_host(host) do
    case :ets.lookup(@host_index, host) do
      [{^host, id}] -> get(id)
      [] -> {:error, :not_found}
    end
  end

  @doc """
  High-performance lookup by host, returns nil if not found.
  """
  def get_by_host!(host) do
    case :ets.lookup(@host_index, host) do
      [{^host, id}] -> get!(id)
      [] -> nil
    end
  end

  @doc """
  High-performance lookup by name (O(1)).
  """
  def get_by_name(name) do
    case :ets.lookup(@name_index, name) do
      [{^name, id}] -> get(id)
      [] -> {:error, :not_found}
    end
  end

  @doc """
  Gets the master site.
  Returns {:ok, site} if master site exists, {:error, :not_found} otherwise.
  """
  def get_by_master do
    :ets.tab2list(@main_table)
    |> Enum.find(fn
      {_id, _name, _host, _priority, _active, true, _mode, _frontend, _origins} -> true
      _ -> false
    end)
    |> case do
      {id, name, host, priority, active, master, mode, frontend_domain, allowed_origins} ->
        {:ok,
         %{
           id: id,
           name: name,
           host: host,
           priority: priority,
           active: active,
           master: master,
           mode: mode,
           frontend_domain: frontend_domain,
           allowed_origins: allowed_origins
         }}

      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  Gets the master site, returns nil if not found.
  """
  def get_by_master! do
    case get_by_master() do
      {:ok, site} -> site
      _ -> nil
    end
  end

  @doc """
  `site_id` itself, or the master site's id for `nil`: the site whose own settings a scope reads
  when a master has none of their own, as they sign in on the master site only. `nil` while the
  installation has no master site.
  """
  @spec or_master(String.t() | nil) :: String.t() | nil
  def or_master(nil) do
    case get_by_master() do
      {:ok, %{id: id}} -> id
      {:error, :not_found} -> nil
    end
  end

  def or_master(site_id), do: site_id

  @doc "Whether `site_id` is the master site."
  @spec master_site?(String.t() | nil) :: boolean()
  def master_site?(site_id), do: is_binary(site_id) and or_master(nil) == site_id

  @doc """
  Gets site by ID.
  """
  def get(id) do
    case :ets.lookup(@main_table, id) do
      [{^id, name, host, priority, active, master, mode, frontend_domain, allowed_origins}] ->
        {:ok,
         %{
           id: id,
           name: name,
           host: host,
           priority: priority,
           active: active,
           master: master,
           mode: mode,
           frontend_domain: frontend_domain,
           allowed_origins: allowed_origins
         }}

      [] ->
        {:error, :not_found}
    end
  end

  @doc """
  Gets site by ID, returns nil if not found.
  """
  def get!(id) do
    case :ets.lookup(@main_table, id) do
      [{^id, name, host, priority, active, master, mode, frontend_domain, allowed_origins}] ->
        %{
          id: id,
          name: name,
          host: host,
          priority: priority,
          active: active,
          master: master,
          mode: mode,
          frontend_domain: frontend_domain,
          allowed_origins: allowed_origins
        }

      [] ->
        nil
    end
  end

  @doc """
  Whether the tables exist and their first load from the database has run (in a test run, where
  nothing is loaded, once the process has started). One ETS lookup, no call to the process, so a
  process that starts before `SiteState` can ask it at any time. See "Waiting for the first load".
  """
  @spec loaded?() :: boolean()
  def loaded?, do: :ets.whereis(@loaded_marker) != :undefined

  @doc """
  Gets all active sites sorted by priority DESC, or `[]` while `loaded?/0` is false.
  Note: For large datasets, consider using paginate/1 or stream/1 instead.
  """
  @spec get_active_sites() :: [map()]
  def get_active_sites, do: active_sites(loaded?())

  defp active_sites(false), do: []

  defp active_sites(true) do
    :ets.tab2list(@main_table)
    |> Enum.filter(fn
      {_id, _name, _host, _priority, true, _master, _mode, _frontend, _origins} -> true
      _ -> false
    end)
    |> Enum.map(fn {id, name, host, priority, active, master, mode, frontend_domain,
                    allowed_origins} ->
      %{
        id: id,
        name: name,
        host: host,
        priority: priority,
        active: active,
        master: master,
        mode: mode,
        frontend_domain: frontend_domain,
        allowed_origins: allowed_origins
      }
    end)
    |> Enum.sort_by(& &1.priority, :desc)
  end

  @doc """
  High-performance paginated query with sorting by priority DESC.

  ## Options
    * `:page` - Page number (default: 1)
    * `:limit` - Items per page (default: 20)
    * `:active` - Filter by active status (default: nil, shows all)
    * `:sort` - Sort field, :priority or :name (default: :priority)
    * `:order` - Sort order, :asc or :desc (default: :desc for priority, :asc for name)

  ## Examples

      MishkaCmsCore.Runtime.States.SiteState.paginate(%{page: 1, limit: 20, active: true})
  """
  def paginate(opts \\ %{}) do
    page = opts[:page] || 1
    limit = opts[:limit] || 20
    offset = (page - 1) * limit
    active_filter = opts[:active]
    sort_field = opts[:sort] || :priority
    sort_order = opts[:order] || if sort_field == :priority, do: :desc, else: :asc

    # Get all records and filter
    all_sites =
      :ets.tab2list(@main_table)
      |> Enum.map(fn {id, name, host, priority, active, master, mode, frontend_domain,
                      allowed_origins} ->
        %{
          id: id,
          name: name,
          host: host,
          priority: priority,
          active: active,
          master: master,
          mode: mode,
          frontend_domain: frontend_domain,
          allowed_origins: allowed_origins
        }
      end)
      |> filter_by_active(active_filter)
      |> sort_sites(sort_field, sort_order)

    # Calculate pagination
    total = length(all_sites)
    total_pages = ceil(total / limit)

    # Get page data
    data =
      all_sites
      |> Enum.drop(offset)
      |> Enum.take(limit)

    %{
      data: data,
      page: page,
      limit: limit,
      total: total,
      total_pages: total_pages,
      has_next: page < total_pages,
      has_prev: page > 1
    }
  end

  @doc """
  Stream all sites for memory-efficient processing.

  ## Options
    * `:active` - Filter by active status (default: nil, shows all)
    * `:sort` - Sort field, :priority or :name (default: :priority)
    * `:order` - Sort order, :asc or :desc (default: :desc for priority, :asc for name)
    * `:chunk_size` - Number of records per chunk (default: 100)

  ## Examples

      MishkaCmsCore.Runtime.States.SiteState.stream(%{active: true})
      |> Stream.each(fn site -> IO.inspect(site) end)
      |> Stream.run()
  """
  def stream(opts \\ %{}) do
    active_filter = opts[:active]
    sort_field = opts[:sort] || :priority
    sort_order = opts[:order] || if sort_field == :priority, do: :desc, else: :asc

    # Get all sites, convert to maps, filter and sort
    :ets.tab2list(@main_table)
    |> Enum.map(fn {id, name, host, priority, active, master, mode, frontend_domain,
                    allowed_origins} ->
      %{
        id: id,
        name: name,
        host: host,
        priority: priority,
        active: active,
        master: master,
        mode: mode,
        frontend_domain: frontend_domain,
        allowed_origins: allowed_origins
      }
    end)
    |> filter_by_active(active_filter)
    |> sort_sites(sort_field, sort_order)
    |> Stream.unfold(fn
      [] -> nil
      [h | t] -> {h, t}
    end)
  end

  @doc """
  Gets sites by priority range.
  """
  def get_by_priority_range(min_priority, max_priority) do
    :ets.tab2list(@main_table)
    |> Enum.filter(fn
      {_id, _name, _host, priority, _active, _master, _mode, _frontend, _origins} ->
        priority >= min_priority and priority <= max_priority

      _ ->
        false
    end)
    |> Enum.map(fn {id, name, host, priority, active, master, mode, frontend_domain,
                    allowed_origins} ->
      %{
        id: id,
        name: name,
        host: host,
        priority: priority,
        active: active,
        master: master,
        mode: mode,
        frontend_domain: frontend_domain,
        allowed_origins: allowed_origins
      }
    end)
    |> Enum.sort_by(& &1.priority, :desc)
  end

  @doc """
  Fast check if a host exists.
  """
  def host_exists?(host), do: :ets.member(@host_index, host)

  @doc """
  Fast check if a site exists.
  """
  def exists?(id), do: :ets.member(@main_table, id)

  @doc """
  Sets a site as master, unsetting any existing master site.
  """
  def set_master(site_id) do
    # First, get the site to ensure it exists
    case get(site_id) do
      {:ok, site} ->
        # Unset any existing master
        :ets.tab2list(@main_table)
        |> Enum.each(&unset_other_master(&1, site_id))

        # Set the new master
        :ets.insert(
          @main_table,
          {site.id, site.name, site.host, site.priority, site.active, true, site.mode,
           site.frontend_domain, site.allowed_origins}
        )

        {:ok, %{site | master: true}}

      error ->
        error
    end
  end

  defp unset_other_master(
         {id, name, host, priority, active, true, mode, frontend_domain, allowed_origins},
         site_id
       )
       when id != site_id do
    :ets.insert(
      @main_table,
      {id, name, host, priority, active, false, mode, frontend_domain, allowed_origins}
    )
  end

  defp unset_other_master(_row, _site_id), do: :ok

  @doc """
  Unsets the master site (finds the current master and sets its master flag to false).
  Returns {:ok, site} with the updated site, or {:error, :not_found} if no master exists.
  """
  def unset_master do
    case get_by_master() do
      {:ok, site} ->
        # Update the master site to have master = false
        :ets.insert(
          @main_table,
          {site.id, site.name, site.host, site.priority, site.active, false, site.mode,
           site.frontend_domain, site.allowed_origins}
        )

        {:ok, %{site | master: false}}

      error ->
        error
    end
  end

  @doc """
  Deletes a site by ID.
  """
  def delete(id) do
    cleanup_old_indexes(id)
    :ets.delete(@allowed_origins_index, id)
    :ets.delete(@main_table, id)

    MishkaInstaller.Event.Hook.call("runtime:state:site:changed", %{op: :delete, key: id},
      return: false
    )

    MishkaCmsCore.Runtime.SiteAvailability.changed(id)

    :ok
  end

  @doc """
  Remembers that the site `site_id` — `nil` for the global scope — has an active component named
  `name`.
  """
  @spec put_component(String.t() | nil, String.t()) :: :ok
  def put_component(site_id, name) when is_binary(name) do
    :ets.insert(@components_index, {{site_id, name}})
    :ok
  end

  @doc "Forgets the component named `name` of the site `site_id` — `nil` for the global scope."
  @spec delete_component(String.t() | nil, String.t()) :: :ok
  def delete_component(site_id, name) when is_binary(name) do
    :ets.delete(@components_index, {site_id, name})
    :ok
  end

  @doc """
  Whether the site `site_id` — `nil` for the global scope — has an active component named `name`.
  One ETS lookup, and nothing is made from a name it does not know.
  """
  @spec component?(String.t() | nil, String.t()) :: boolean()
  def component?(site_id, name) when is_binary(name),
    do: :ets.member(@components_index, {site_id, name})

  def component?(_site_id, _name), do: false

  @doc """
  The active, unarchived editions of the language group `group` on the site `site_id`, each as its
  stored path, its language and its `extra` — what `MishkaCmsCore.Runtime.PageEditions.editions/2`
  offers beside a page. One ETS range read, and no query: a group nothing is known of has no
  editions.

      SiteState.page_editions(site.id, about.language_group_id)
      #=> [%{path: "/about", language: "en", extra: %{}},
      #    %{path: "/ar/about", language: "ar", extra: %{}}]
  """
  @spec page_editions(String.t(), String.t()) :: [
          %{path: String.t(), language: String.t() | nil, extra: map() | nil}
        ]
  def page_editions(site_id, group) when is_binary(site_id) and is_binary(group),
    do: :ets.select(@page_editions_index, [{{{site_id, group, :_}, :"$1"}, [], [:"$1"]}])

  def page_editions(_site_id, _group), do: []

  @doc """
  Keeps the page row `page` in the editions index as it is now: under its site and language group
  while it is active and unarchived, and out of it otherwise. A page moved to another group leaves
  its old one in the same call, and no other row is touched.

  `MishkaCmsCore.Runtime.Resources.Notifiers.PageEditions` calls it on the node that wrote the row,
  and this process on every other one, from the row the write's broadcast carries.
  """
  @spec put_page_edition(map()) :: :ok
  def put_page_edition(%{id: id, site_id: site_id, active: true} = page)
      when is_binary(id) and is_binary(site_id) do
    if is_nil(Map.get(page, :archived_at)) and indexed?() do
      group = page.language_group_id || id
      :ets.insert(@page_editions_index, {{site_id, group, id}, Map.take(page, @edition_fields)})

      # After the insert, so a page whose group is unchanged is never missing from it.
      :ets.select_delete(@page_editions_index, [
        {{{site_id, :"$1", id}, :_}, [{:"=/=", :"$1", group}], [true]}
      ])

      :ok
    else
      delete_page_edition(page)
    end
  end

  def put_page_edition(page), do: delete_page_edition(page)

  @doc "Takes the page row `page` out of the editions index — archived, deleted or switched off."
  @spec delete_page_edition(map()) :: :ok
  def delete_page_edition(%{id: id, site_id: site_id})
      when is_binary(id) and is_binary(site_id) do
    if indexed?(),
      do: :ets.select_delete(@page_editions_index, [{{{site_id, :_, id}, :_}, [], [true]}])

    :ok
  end

  def delete_page_edition(_page), do: :ok

  @doc """
  Puts every page of `pages` in the editions index at once — the boot's batch, from a read of the
  active pages alone (see `MishkaCmsCore.Runtime.Handlers.BootHandler.load_page_editions/0`).
  """
  @spec save_page_editions([map()]) :: :ok
  def save_page_editions(pages) when is_list(pages) do
    :ets.insert(
      @page_editions_index,
      for(
        %{id: id, site_id: site_id} = page <- pages,
        is_binary(site_id),
        do: {{site_id, page.language_group_id || id, id}, Map.take(page, @edition_fields)}
      )
    )

    :ok
  end

  @doc """
  The published head code entries of `site_id`, oldest first, each with its items already parsed —
  see `MishkaCmsCore.Runtime.HeadCodes`. One ETS range read, and no query.
  """
  @spec head_codes(String.t() | nil) :: [map()]
  def head_codes(site_id) when is_binary(site_id) do
    case head_codes_indexed?() do
      true -> :ets.select(@head_codes_index, [{{{site_id, :_}, :"$1"}, [], [:"$1"]}])
      false -> []
    end
  end

  def head_codes(_site_id), do: []

  @doc """
  Keeps the head code row `entry` in the index as it is now: parsed, while it is published and
  unarchived and its code keeps something; out of it otherwise.

  `MishkaCmsCore.Runtime.Resources.Notifiers.HeadCodes` calls it on the node that wrote the row, and
  this process on every other one, from the row the write's broadcast carries.
  """
  @spec put_head_code(map()) :: :ok
  def put_head_code(%{id: id, site_id: site_id, published: true} = entry)
      when is_binary(id) and is_binary(site_id) do
    with nil <- Map.get(entry, :archived_at),
         true <- head_codes_indexed?(),
         {:ok, row} <- head_code_row(entry) do
      :ets.insert(@head_codes_index, row)
      :ok
    else
      _not_served -> delete_head_code(entry)
    end
  end

  def put_head_code(entry), do: delete_head_code(entry)

  @doc "Takes the head code row `entry` out of the index: a draft, archived or deleted."
  @spec delete_head_code(map()) :: :ok
  def delete_head_code(%{id: id, site_id: site_id}) when is_binary(id) and is_binary(site_id) do
    if head_codes_indexed?(), do: :ets.delete(@head_codes_index, {site_id, id})
    :ok
  end

  def delete_head_code(_entry), do: :ok

  @doc """
  Puts every row of `entries` in the head code index at once: the boot's batch, from a read of the
  published entries alone (see `MishkaCmsCore.Runtime.Handlers.BootHandler.load_head_codes/0`).
  """
  @spec save_head_codes([map()]) :: :ok
  def save_head_codes(entries) when is_list(entries) do
    rows =
      for entry <- entries,
          {:ok, row} <- [head_code_row(entry)],
          do: row

    :ets.insert(@head_codes_index, rows)
    :ok
  end

  defp head_code_row(%{id: id, site_id: site_id, code: code} = entry) when is_binary(site_id) do
    case MishkaCmsCore.Runtime.HeadCodes.parse(code) do
      {:ok, items} ->
        {:ok,
         {{site_id, id},
          %{
            id: id,
            name: entry.name,
            scope: entry.scope,
            paths: entry.paths || [],
            origins: entry.origins || [],
            items: Enum.map(items, &Map.put(&1, :key, id))
          }}}

      :error ->
        :error
    end
  end

  defp head_code_row(_entry), do: :error

  @doc """
  Returns the number of sites.
  """
  def count, do: :ets.info(@main_table, :size)

  @doc """
  Clears all data from all tables.
  """
  def clear do
    Enum.each(@tables, fn table ->
      if :ets.whereis(table) != :undefined do
        :ets.delete_all_objects(table)
      end
    end)

    :ok
  end

  @doc """
  Everything the tables hold now, for `restore/1` (test helper).

      snapshot = SiteState.snapshot()
      on_exit(fn -> SiteState.restore(snapshot) end)
  """
  @spec snapshot() :: %{atom() => [tuple()]}
  def snapshot, do: Map.new(@tables, &{&1, :ets.tab2list(&1)})

  @doc """
  Puts the tables back to a `snapshot/0` (test helper). It reads no database, so it works from an
  `on_exit`, once the test's rows have rolled back and only these entries are left of them.
  """
  @spec restore(%{atom() => [tuple()]}) :: :ok
  def restore(snapshot) do
    Enum.each(snapshot, fn {table, entries} ->
      :ets.delete_all_objects(table)
      :ets.insert(table, entries)
    end)
  end

  ####################################################################################
  ########################### (▰˘◡˘▰) Server API (▰˘◡˘▰) #############################
  ####################################################################################

  @impl true
  def init(_opts) do
    # Create main table with read optimization
    :ets.new(@main_table, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true,
      decentralized_counters: true
    ])

    # Create index tables
    :ets.new(@host_index, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    :ets.new(@name_index, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    :ets.new(@allowed_origins_index, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    :ets.new(@components_index, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    :ets.new(@page_editions_index, [
      :ordered_set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    :ets.new(@head_codes_index, [
      :ordered_set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    # THE WRITE IS OFTEN NOT THIS NODE'S. These tables are per node and `DNSCluster` means there are
    # usually several, so a site created, renamed, activated or destroyed on one node left every
    # other one resolving hosts against a stale table — a request answered by the wrong site, or by
    # a 404 for a site that exists. `MishkaCmsCore.Runtime.Site` already publishes through
    # `Ash.Notifier.PubSub`, and Phoenix.PubSub carries it across connected nodes; only the listening
    # was missing. Same fix, same reason, as `MishkaCmsCore.Runtime.States.SettingsState`.
    #
    # A page's editions the same way: `MishkaCmsCore.Runtime.Page` publishes too, so a translation
    # added, moved or removed on one node is offered, or no longer offered, on every other.
    #
    # And a site's head code: an entry published on one node is drawn by every other.
    for topic <- @site_topics ++ @page_topics ++ @head_code_topics,
        do: Phoenix.PubSub.subscribe(@pubsub, topic)

    {:ok, %{}, {:continue, :load}}
  end

  # Self-heal on (re)start: an owner crash empties these tables, so rebuild them from the DB by
  # reusing the same streaming loader BootHandler runs at boot (`BootHandler.load_sites/0`).
  # Skipped in test — the suite seeds SiteState directly and a GenServer can't see a test
  # transaction's rows anyway; tests drive `BootHandler.load_sites/0` from their own process.
  @impl true
  def handle_continue(:load, state) do
    if !Application.get_env(:mishka_cms_core, :env_test?, false), do: BootHandler.load_sites()
    :ets.new(@loaded_marker, [:set, :protected, :named_table])
    {:noreply, state}
  end

  # A BROADCAST THIS NODE SENT IS ONE THIS NODE HAS ALREADY APPLIED. `Changes.ScheduleSiteRuntime`
  # calls `save/1` or `delete/1` from inside the action itself, and it runs `on: [:create, :update,
  # :destroy]` — which covers every action the resource publishes, since `:activate`, `:deactivate`
  # and `:unarchive` are all update-type. `Phoenix.Endpoint.broadcast/3` delivers to local
  # subscribers as well as remote ones, so without this the writing node applies its own write twice.
  #
  # In ETS that would be harmless. It is not harmless in the `runtime:state:site:changed`
  # announcement that `save/1` and `delete/1` fire: that is a mishka_installer event a plugin can
  # register on, its whole payload is `%{op:, key:}`, and a plugin cannot tell the second call from
  # the first. An invalidation would shrug; anything that counts, appends to a log, enqueues a job or
  # posts a webhook would do it twice for one site change. Ash stamps the sending process onto the
  # notification, so the node it came from is known for free.
  #
  # A page's edition is no different: `MishkaCmsCore.Runtime.Resources.Notifiers.PageEditions` puts
  # it from the writing process once the row is committed, so the page that writer opens next
  # already offers it.
  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{from: from}},
        state
      )
      when node(from) == node() do
    {:noreply, state}
  end

  # Applied straight from the notification, through the same `save/1` and `delete/1` every local
  # write uses, so the four tables and their indexes stay consistent by construction. Deliberately no
  # database read: this process owns no Ecto sandbox connection, and a query here would sit in front
  # of every host lookup in the system.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "site:destroyed",
          payload: %Ash.Notifier.Notification{data: %{id: id}}
        },
        state
      ) do
    delete(id)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: topic,
          payload: %Ash.Notifier.Notification{data: %{id: _id} = site}
        },
        state
      )
      when topic in ["site:created", "site:updated"] do
    # `save/1` answers `{:error, :host_already_exists}` when another site already holds the host. On
    # this path that means the two nodes disagree about which site owns it, and the row that wrote it
    # is the one the database agreed with — but repairing that needs a read, which is what this
    # function must not do, so it is logged and left for the next `BootHandler.load_sites/0`.
    case save(site) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "[SiteState] ignored a #{topic} broadcast for #{site.id}: #{inspect(reason)}"
        )
    end

    {:noreply, state}
  end

  # Another node's page write, from the row its broadcast carries and with no read, for the reason
  # the site clauses above give. Only this page's row moves: its group's other editions, and every
  # module compiled from them, stay as they are, and read the change on their next render.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "page:destroyed",
          payload: %Ash.Notifier.Notification{data: %{id: _id} = page}
        },
        state
      ) do
    delete_page_edition(page)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: topic,
          payload: %Ash.Notifier.Notification{data: %{id: _id} = page}
        },
        state
      )
      when topic in ["page:created", "page:updated"] do
    put_page_edition(page)
    {:noreply, state}
  end

  # Another node's head code write, from the row its broadcast carries and with no read.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "head_code:destroyed",
          payload: %Ash.Notifier.Notification{data: %{id: _id} = entry}
        },
        state
      ) do
    delete_head_code(entry)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: topic,
          payload: %Ash.Notifier.Notification{data: %{id: _id} = entry}
        },
        state
      )
      when topic in ["head_code:created", "head_code:updated"] do
    put_head_code(entry)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  ####################################################################################
  ##################### (▰˘◡˘▰) Private Helpers (▰˘◡˘▰) ##############################
  ####################################################################################

  defp check_host_conflict(host, id) do
    case :ets.lookup(@host_index, host) do
      [{^host, existing_id}] when existing_id != id -> {:error, :host_already_exists}
      _ -> :ok
    end
  end

  defp check_name_conflict(name, id) do
    case :ets.lookup(@name_index, name) do
      [{^name, existing_id}] when existing_id != id -> {:error, :name_already_exists}
      _ -> :ok
    end
  end

  defp cleanup_old_indexes(id) do
    case :ets.lookup(@main_table, id) do
      [{^id, name, host, _priority, _active, _master, _mode, _frontend, _origins}] ->
        :ets.delete(@host_index, host)
        :ets.delete(@name_index, name)

      [] ->
        :ok
    end
  end

  # A PAGE WRITTEN BEFORE THIS PROCESS STARTED, or where it never does — a script run without the
  # application — has no index to keep. The boot reads every page anyway, and a write must not fail
  # after its row is committed for want of a cache.
  defp indexed?, do: :ets.whereis(@page_editions_index) != :undefined

  defp head_codes_indexed?, do: :ets.whereis(@head_codes_index) != :undefined

  defp origins_record(id, host, frontend_domain, allowed_origins) do
    site = %{host: host, frontend_domain: frontend_domain, allowed_origins: allowed_origins}
    {id, MapSet.new(OriginValidator.site_origins(site))}
  end

  defp filter_by_active(sites, nil), do: sites
  defp filter_by_active(sites, active), do: Enum.filter(sites, &(&1.active == active))

  defp sort_sites(sites, :priority, :desc), do: Enum.sort_by(sites, & &1.priority, :desc)
  defp sort_sites(sites, :priority, :asc), do: Enum.sort_by(sites, & &1.priority, :asc)
  defp sort_sites(sites, :name, :desc), do: Enum.sort_by(sites, & &1.name, :desc)
  defp sort_sites(sites, :name, :asc), do: Enum.sort_by(sites, & &1.name, :asc)
  defp sort_sites(sites, _, _), do: sites

  # `MishkaCmsCore.Runtime.Site` types `mode` as an atom constrained to three values, so that is what
  # this table holds — one shape, whichever caller wrote it. A string is accepted for the three that
  # exist, because a seed or an older row may carry one, and anything else becomes the default.
  #
  # Matched, never converted: `String.to_atom/1` here would let whoever names a mode add an entry to
  # a table the VM never empties.
  @spec mode(term()) :: :api_only | :phoenix_only | :hybrid
  defp mode(mode) when mode in [:api_only, :phoenix_only, :hybrid], do: mode
  defp mode("api_only"), do: :api_only
  defp mode("phoenix_only"), do: :phoenix_only
  defp mode("hybrid"), do: :hybrid
  defp mode(_unknown), do: :hybrid
end
