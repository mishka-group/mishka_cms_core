# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.States.SettingsState do
  @moduledoc """
  ETS-backed cache of the CMS settings, loaded once at boot and refreshed on change so reads are
  lock-free on every request (mirrors `MishkaCmsCore.Runtime.States.SiteState`). The durable source
  of truth is `MishkaCmsCore.Runtime.Setting`; application code should go through the
  `MishkaCmsCore.Settings` facade rather than this module directly.

  Settings are multitenant (see `MishkaCmsCore.Runtime.Setting`), so each entry is keyed by
  `{site_id, key}` — `site_id = nil` is the GLOBAL value, a `site_id` is that site's override. A read
  for a site resolves **site value → global value → default**, all from ETS with no GenServer hop.

  ## When the database does not answer

  A read that failed says nothing about a setting, so what is known stays, and it is read again every
  half second, the first time within a second, until the database answers, or until a broadcast,
  `put/3` or `delete/2` says what it is.
  A reload is the same: the table is changed once the rows are read. A start whose first read fails
  is no start, so a server never answers as if nothing were set.

  ## Telemetry

    * `[:mishka_cms, :settings, :unread]` for each read that failed, with the measurement `:count` and
      the metadata `:site_id` and `:key`, or `key: :all` for a reload. The log has one line, once
      the read after it fails too.
    * `[:mishka_cms, :settings, :read_again]` once what was unread is read, `:count` the number of
      those reads.
  """
  use GenServer

  require Ash.Query
  require Logger

  @table :mishka_cms_settings
  @pubsub MishkaCmsCore.PubSub

  # Both topics `MishkaCmsCore.Runtime.Setting`'s `pub_sub` block publishes without a site segment.
  # Its `[[nil, :site_id], "updated"]` shape emits the site-scoped topic AND this one for every
  # write, global or per-site, so these two see everything.
  @topics ["setting:updated", "setting:destroyed"]

  @read_again_after 500

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Lock-free read of a setting's stored map for `site_id` (nil = global). A per-site lookup that misses
  falls back to the global value, then to `default`.
  """
  @spec get(term(), String.t(), term()) :: term()
  def get(site_id, key, default \\ nil)

  def get(nil, key, default) do
    case :ets.lookup(@table, {nil, key}) do
      [{_, value}] -> value
      [] -> default
    end
  end

  def get(site_id, key, default) do
    case :ets.lookup(@table, {site_id, key}) do
      [{_, value}] -> value
      [] -> get(nil, key, default)
    end
  end

  @doc """
  Lock-free read of a site's OWN stored map, with no fallback to the global value: `default` when the
  site holds none.
  """
  @spec get_own(String.t(), String.t(), term()) :: term()
  def get_own(site_id, key, default \\ nil) do
    case :ets.lookup(@table, {site_id, key}) do
      [{_, value}] -> value
      [] -> default
    end
  end

  @doc """
  Each site's OWN stored map of `key`, as `%{site_id => value_map}`: only the sites that hold one,
  and never the global value.
  """
  @spec per_site(String.t()) :: %{optional(String.t()) => term()}
  def per_site(key) do
    for {{site_id, ^key}, value} <- :ets.match_object(@table, {{:_, key}, :_}),
        is_binary(site_id),
        into: %{},
        do: {site_id, value}
  end

  @doc "All GLOBAL settings (site_id nil) as `%{key => value_map}` — used for default seeding."
  @spec all_global() :: %{optional(String.t()) => term()}
  def all_global do
    @table
    |> :ets.match_object({{nil, :_}, :_})
    |> Map.new(fn {{nil, key}, value} -> {key, value} end)
  end

  @doc """
  Reconcile one `{site_id, key}` entry with the database (called by the facade after a durable write).
  Re-reading inside the serialized GenServer makes the cache reflect DB-commit order, not caller
  arrival order — so concurrent writes to the same key converge on the committed value, and a removed
  row drops from the cache. A read that fails changes nothing and is tried again (see the moduledoc).

  It waits as long as the read may take: the writer tells the other nodes afterwards, and one that
  gave up here would leave them with the old value.
  """
  @spec refresh_key(term(), String.t()) :: :ok
  def refresh_key(site_id, key),
    do: GenServer.call(__MODULE__, {:refresh_key, site_id, key}, :infinity)

  @doc "Upsert a setting into the cache directly (test/seed helper; the arçade uses `refresh_key/2`)."
  @spec put(term(), String.t(), term()) :: :ok
  def put(site_id, key, value), do: GenServer.call(__MODULE__, {:put, site_id, key, value})

  @doc "Drop a setting from the cache."
  @spec delete(term(), String.t()) :: :ok
  def delete(site_id, key), do: GenServer.call(__MODULE__, {:delete, site_id, key})

  @doc """
  Everything the cache holds now, for `restore/1` (test helper).

      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
  """
  @spec snapshot() :: [{{String.t() | nil, String.t()}, term()}]
  def snapshot, do: :ets.tab2list(@table)

  @doc """
  Puts the cache back to a `snapshot/0` (test helper). It reads no database, so it works from an
  `on_exit`, which a `refresh/0` there does not: that one runs before the test's transaction rolls
  back, and loads the test's own writes back into the cache.
  """
  @spec restore([{{String.t() | nil, String.t()}, term()}]) :: :ok
  def restore(entries), do: GenServer.call(__MODULE__, {:restore, entries})

  @doc "Reload every setting from the database into ETS."
  @spec refresh() :: :ok
  def refresh, do: GenServer.call(__MODULE__, :refresh)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])

    # THE WRITE IS OFTEN NOT THIS NODE'S. `MishkaCmsCore.Settings.put/3` refreshes the key locally
    # the moment its Ash write returns, which is the whole story on one machine — but this cache is
    # per node and `DNSCluster` means there are usually several, so a setting changed on one node
    # stayed stale on every other one until that node restarted. Nothing new is needed to fix it:
    # `MishkaCmsCore.Runtime.Setting` already publishes through `Ash.Notifier.PubSub`, and
    # Phoenix.PubSub carries a broadcast across every connected node. Only the listening was missing.
    for topic <- @topics, do: Phoenix.PubSub.subscribe(@pubsub, topic)

    case load_all() do
      :ok -> {:ok, %{unread: [], fresh: [], again: nil}}
      {:error, error} -> {:stop, error}
    end
  end

  @impl true
  def handle_call({:refresh_key, site_id, key}, _from, state) do
    case load_one({site_id, key}) do
      {:ok, stored} ->
        hold({site_id, key}, stored)
        written(site_id, key)
        {:reply, :ok, known(state, {site_id, key})}

      {:error, _error} ->
        {:reply, :ok, unread(state, {site_id, key})}
    end
  end

  def handle_call({:put, site_id, key, value}, _from, state) do
    :ets.insert(@table, {{site_id, key}, value})
    written(site_id, key)
    {:reply, :ok, known(state, {site_id, key})}
  end

  def handle_call({:delete, site_id, key}, _from, state) do
    :ets.delete(@table, {site_id, key})
    written(site_id, key)
    {:reply, :ok, known(state, {site_id, key})}
  end

  def handle_call(:refresh, _from, state) do
    case load_all() do
      :ok -> {:reply, :ok, state}
      {:error, _error} -> {:reply, :ok, unread(state, :all)}
    end
  end

  def handle_call({:restore, entries}, _from, state) do
    :ets.delete_all_objects(@table)
    :ets.insert(@table, entries)
    MishkaCmsCore.Runtime.States.TranslationsState.languages_changed()
    MishkaCmsCore.Runtime.SiteAvailability.changed(nil)
    MishkaCmsCore.Runtime.RenderMetrics.switch_changed()
    MishkaCmsCore.Agent.Receipts.switch_changed()
    {:reply, :ok, %{state | unread: [], fresh: []}}
  end

  # TAKES THE ROW OFF THE BROADCAST, AND DOES NOT GO BACK TO THE DATABASE FOR IT. Re-reading would
  # be the obvious thing and is wrong here twice over: this process owns no Ecto sandbox connection,
  # so under test the read kills the cache and the supervision tree with it, and in production it
  # would put a query on a GenServer that every setting read in the system waits behind. The
  # notification already carries the row Ash just wrote, which is the value as of that write — the
  # only thing a re-read could add is a LATER write, and that one is arriving on this same topic
  # right behind it.
  #
  # A broadcast that changes nothing here is not announced. On the node that wrote the row,
  # `MishkaCmsCore.Settings.put/3` has already refreshed the key through `refresh_key/2`, which
  # announced it, before the broadcast reaches this process. Announcing it again would tell the open
  # pages, a plugin on `runtime:state:sidebar:changed` and the sites' availability about one write
  # twice, the second time after the writer had returned.
  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "setting:updated",
          payload: %Ash.Notifier.Notification{data: %{key: key, value: value} = data}
        },
        state
      ) do
    entry = {Map.get(data, :site_id), key}
    settle(entry, [value])
    {:noreply, known(state, entry)}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "setting:destroyed",
          payload: %Ash.Notifier.Notification{data: %{key: key} = data}
        },
        state
      ) do
    entry = {Map.get(data, :site_id), key}
    settle(entry, [])
    {:noreply, known(state, entry)}
  end

  # What turned unread since the last look waits for the next one: the broadcast of its own write is
  # on its way, and says more than a read.
  def handle_info(:read_again, %{unread: unread, fresh: fresh, again: again} = state) do
    case read_again(unread) do
      :ok ->
        if unread != [], do: count_read(unread)
        {:noreply, look_again(%{state | unread: fresh, fresh: [], again: :first})}

      {:error, error, still} ->
        if again != :told, do: tell(error)
        {:noreply, look_again(%{state | unread: still ++ fresh, fresh: [], again: :told})}
    end
  end

  # A subscriber hears whatever else shares its topics; anything not shaped like a setting is not ours.
  def handle_info(_message, state), do: {:noreply, state}

  defp hold(entry, [value]), do: :ets.insert(@table, {entry, value})
  defp hold(entry, []), do: :ets.delete(@table, entry)

  # Holds what is stored, and tells it only when that is new here.
  defp settle({site_id, key} = entry, stored) do
    if Enum.map(:ets.lookup(@table, entry), &elem(&1, 1)) != stored do
      hold(entry, stored)
      written(site_id, key)
    end
  end

  # One timer for all that is unread: `again` is `nil` when none runs, and `:told` once the log says
  # that the database is away.
  defp unread(%{unread: unread, fresh: fresh, again: again} = state, what) do
    count_unread(what)
    fresh = if what in unread, do: fresh, else: Enum.uniq(fresh ++ [what])
    state = %{state | fresh: fresh}
    if is_nil(again), do: look_again(%{state | again: :first}), else: state
  end

  defp look_again(%{unread: [], fresh: []} = state), do: %{state | again: nil}

  defp look_again(state) do
    Process.send_after(self(), :read_again, @read_again_after)
    state
  end

  defp known(%{unread: unread, fresh: fresh} = state, entry),
    do: %{state | unread: List.delete(unread, entry), fresh: List.delete(fresh, entry)}

  defp count_read(unread),
    do: :telemetry.execute([:mishka_cms, :settings, :read_again], %{count: length(unread)}, %{})

  defp tell(error),
    do:
      Logger.warning(
        "[SettingsState] A setting could not be read, so what is known stays until the database " <>
          "answers: #{reason(error)}"
      )

  defp count_unread(:all), do: count_unread({nil, :all})

  defp count_unread({site_id, key}),
    do:
      :telemetry.execute([:mishka_cms, :settings, :unread], %{count: 1}, %{
        site_id: site_id,
        key: key
      })

  # The first line of what the database said. A query's values are not in it, only their places.
  defp reason(%{errors: [%{error: error} | _more]}) when is_binary(error),
    do: error |> String.split("\n") |> hd()

  defp reason(error), do: inspect(error.__struct__)

  # Answers what is still unread. It stops at the first read that fails: the next ones would each wait
  # for the same database, and so would whoever saves a setting.
  defp read_again([]), do: :ok

  defp read_again([what | later] = unread) do
    case read(what) do
      :ok ->
        read_again(later)

      {:error, error} ->
        count_unread(what)
        {:error, error, unread}
    end
  end

  defp read(:all), do: load_all()

  defp read(entry) do
    with {:ok, stored} <- load_one(entry) do
      settle(entry, stored)
      :ok
    end
  end

  # A SITE'S OFFLINE SWITCH AND ITS SIGN-IN GATE TELL ITS OPEN PAGES, once this node's cache holds the
  # new value, so a page that checks again reads it. `nil` is the global switch, which holds every
  # site.
  defp written(site_id, "cms.offline"),
    do: MishkaCmsCore.Runtime.SiteAvailability.changed(site_id)

  defp written(site_id, "auth." <> _gate),
    do: MishkaCmsCore.Runtime.SiteAvailability.changed(site_id)

  # A SITE'S LANGUAGES decide the chain `t/1` looks a word up along, which
  # `MishkaCmsCore.Runtime.States.TranslationsState` keeps per site and language, and the languages
  # an open admin page may read in.
  defp written(site_id, key)
       when key in ["site.languages", "site.allowed_languages", "site.required_languages"] do
    MishkaCmsCore.Runtime.States.TranslationsState.languages_changed()
    MishkaCmsCore.Runtime.Languages.changed(site_id)
  end

  # A SIDEBAR PLACE'S POSITION OR SWITCH is drawn by every open admin page, so they are told once the
  # cache holds the value.
  defp written(site_id, "sidebar." <> _entry),
    do: MishkaCmsCore.Sidebar.changed(site_id)

  # THE RENDER CLOCK'S SWITCH is read on every component render from `:persistent_term`, so the copy
  # there is replaced once the cache holds the new value.
  defp written(_site_id, "runtime.render_metrics"),
    do: MishkaCmsCore.Runtime.RenderMetrics.switch_changed()

  # THE RECEIPTS' SWITCH is read by every tracked operation from `:persistent_term`, the same way.
  defp written(_site_id, "agent.receipts"),
    do: MishkaCmsCore.Agent.Receipts.switch_changed()

  # AN EXTENSION'S SWITCH DRAWS OR DROPS ITS ENTRIES, so the sidebars open on that site are told too.
  defp written(site_id, key) do
    if MishkaCmsCore.Install.Extensions.active_key?(key),
      do: MishkaCmsCore.Sidebar.changed(site_id),
      else: :ok
  end

  defp load_all do
    with {:ok, settings} <-
           Ash.read(MishkaCmsCore.Runtime.Setting, action: :read_any, authorize?: false) do
      replace(Map.new(settings, &{{&1.site_id, &1.key}, &1.value}))
      MishkaCmsCore.Runtime.States.TranslationsState.languages_changed()
      MishkaCmsCore.Runtime.SiteAvailability.changed(nil)
      MishkaCmsCore.Runtime.RenderMetrics.switch_changed()
      MishkaCmsCore.Agent.Receipts.switch_changed()
      :ok
    end
  end

  # The new rows first, then the old ones go: a reader never meets an empty table.
  defp replace(entries) do
    :ets.insert(@table, Map.to_list(entries))

    for {entry, _value} <- :ets.tab2list(@table),
        not is_map_key(entries, entry),
        do: :ets.delete(@table, entry)
  end

  # What is stored for the entry, `[value]` or `[]`.
  defp load_one({site_id, key}) do
    base = Ash.Query.filter(MishkaCmsCore.Runtime.Setting, key == ^key)

    query =
      if is_nil(site_id),
        do: Ash.Query.filter(base, is_nil(site_id)),
        else: Ash.Query.filter(base, site_id == ^site_id)

    with {:ok, settings} <- Ash.read(query, action: :read_any, authorize?: false),
         do: {:ok, settings |> Enum.take(1) |> Enum.map(& &1.value)}
  end
end
