# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.States.TranslationsState do
  @moduledoc """
  ETS copy of `MishkaCmsCore.Runtime.Translation`, so `t/1` is answered without a query.

  The same shape as `MishkaCmsCore.Runtime.States.SettingsState`, for the same reasons: loaded once
  at boot, then kept current off the resource's own PubSub broadcasts, which reach every node — a
  translation saved on one server is on all of them without a restart.

  Each entry is `{{site_id, language, key}, value, parsed}`, `site_id` nil for a global row, and
  `parsed` the value as a parsed MF2 message (`MishkaCmsCore.Runtime.Message.parse/1`), or `nil` for
  one that does not parse: the message is parsed when it is cached, never when a page renders. Only
  rows that HAVE a value are kept: a registered key nobody has translated is the same to `t/1` as no
  row at all, and it would only cost memory.

  ## The language chain

  A word is looked up along the chain of the language the page is read in, limited to the site's
  languages (`Localize.Locale.fallback_chain/2`): a `fr-CA` page whose site wrote the word in `fr`
  shows the `fr` word. The site's rows along the chain come first, then the global rows along the
  chain, then the key — so a word the site wrote in `fr` beats a global `fr-CA` word. A site that
  does not publish `fr` never shows a `fr` row.

  A chain is computed once per site and language and kept in a second table, which
  `languages_changed/0` empties when `MishkaCmsCore.Runtime.States.SettingsState` holds a new
  `site.languages`, `site.allowed_languages` or `site.required_languages`; a render makes no
  `fallback_chain/2` call and no query.
  """
  use GenServer

  require Ash.Query

  @table :mishka_cms_translations
  @chains :mishka_cms_translation_chains
  @generation :generation
  @pubsub MishkaCmsCore.PubSub

  # `MishkaCmsCore.Runtime.Translation` publishes `[[nil, :site_id], ...]`, which puts every write —
  # global or per site — on these two topics as well as its site-scoped one.
  @topics ["translation:updated", "translation:destroyed"]

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  The value for `key` in `language` on `site_id`, along the language's chain: the site's rows, then
  the global ones, else `nil`.

  No GenServer hop. Never raises: a table that is not there yet is the same as one with nothing in
  it, so a template rendered before this process starts shows its keys.
  """
  @spec lookup(String.t() | nil, String.t(), String.t()) :: String.t() | nil
  def lookup(site_id, language, key) do
    case message(site_id, language, key) do
      {value, _parsed} -> value
      nil -> nil
    end
  end

  @doc """
  `lookup/3`'s row as `{value, parsed}`, `parsed` the cached MF2 message or `nil` when the value
  does not parse, else `nil`.
  """
  @spec message(String.t() | nil, String.t(), String.t()) ::
          {String.t(), Localize.Message.Parsed.t() | nil} | nil
  def message(site_id, language, key) do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      table ->
        chain = chain(site_id, language)

        find(table, site_id, chain, key) || (site_id && find(table, nil, chain, key)) || nil
    end
  end

  defp find(table, site_id, chain, key) do
    Enum.find_value(chain, fn language ->
      case :ets.lookup(table, {site_id, language, key}) do
        [{_entry, value, parsed}] -> {value, parsed}
        [] -> nil
      end
    end)
  end

  @doc """
  The languages a word for a `language` page on `site_id` is looked up in, in order: `language`
  itself when the site publishes it, then the ones `Localize.Locale.fallback_chain/2` falls back
  to, each one of the site's (`MishkaCmsCore.Runtime.Languages.site/1`). With no site, the
  language and every one it falls back to.

      # site.languages ["en", "fr", "fr-CA"]
      TranslationsState.chain(site.id, "fr-CA") #=> ["fr-CA", "fr"]
  """
  @spec chain(String.t() | nil, String.t()) :: [String.t()]
  def chain(site_id, language) do
    case :ets.whereis(@chains) do
      :undefined -> chain_of(site_id, language)
      table -> cached_chain(table, site_id, language)
    end
  end

  # A CHAIN COMPUTED FROM A LIST THE SETTINGS NO LONGER HOLD IS NOT KEPT: the generation is read
  # before the site's languages are, and a chain written after `languages_changed/0` bumped it is
  # taken back out.
  defp cached_chain(table, site_id, language) do
    case :ets.lookup(table, {site_id, language}) do
      [{_entry, chain}] ->
        chain

      [] ->
        generation = generation(table)
        chain = chain_of(site_id, language)
        :ets.insert(table, {{site_id, language}, chain})
        if generation(table) != generation, do: :ets.delete(table, {site_id, language})
        chain
    end
  end

  defp generation(table) do
    case :ets.lookup(table, @generation) do
      [{@generation, generation}] -> generation
      [] -> 0
    end
  end

  # NO SITE, NO LIST TO HOLD IT TO: a render for no site (a global preview) reads the language and
  # what CLDR falls back to from it.
  defp chain_of(nil, language) do
    case Localize.Locale.fallback_chain(language) do
      {:ok, ids} -> Enum.uniq([language | Enum.map(ids, &to_string/1)])
      {:error, _not_a_language} -> [language]
    end
  end

  defp chain_of(site_id, language) do
    languages = MishkaCmsCore.Runtime.Languages.site(site_id)
    fallbacks = fallbacks(language, languages)

    if language in languages,
      do: Enum.uniq([language | fallbacks]),
      else: fallbacks
  end

  # Localize names a fallback by the CLDR locale its tag resolves to (`pt` for `pt-BR`), whatever
  # the host's supported locales match it to, so each is read back as the site's own code for it.
  defp fallbacks(language, languages) do
    case Localize.Locale.fallback_chain(language, supported: languages) do
      {:ok, ids} -> for id <- ids, code <- languages, cldr_id(code) == id, uniq: true, do: code
      {:error, _not_a_language} -> []
    end
  end

  defp cldr_id(code) do
    case Localize.validate_locale(code) do
      {:ok, %Localize.LanguageTag{resolved_locale_id: id}} -> id
      {:error, _not_a_language} -> nil
    end
  end

  @doc """
  Forgets every cached chain, for `MishkaCmsCore.Runtime.States.SettingsState` to call once it
  holds a new list of languages.
  """
  @spec languages_changed() :: :ok
  def languages_changed do
    case :ets.whereis(@chains) do
      :undefined ->
        :ok

      table ->
        :ets.update_counter(table, @generation, 1, {@generation, 0})
        :ets.select_delete(table, [{{{:_, :_}, :_}, [], [true]}])
        :ok
    end
  end

  @doc "Every language a cached translation is written in."
  @spec languages() :: [String.t()]
  def languages do
    case :ets.whereis(@table) do
      :undefined ->
        []

      table ->
        table
        |> :ets.match({{:_, :"$1", :_}, :_, :_})
        |> List.flatten()
        |> Enum.uniq()
    end
  end

  @doc "Put one translation in the cache directly (test and seed helper)."
  @spec put(String.t() | nil, String.t(), String.t(), String.t() | nil) :: :ok
  def put(site_id, language, key, value),
    do: GenServer.call(__MODULE__, {:put, site_id, language, key, value})

  @doc "Reload every translation from the database."
  @spec refresh() :: :ok
  def refresh, do: GenServer.call(__MODULE__, :refresh)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    :ets.new(@chains, [:named_table, :set, :public, read_concurrency: true])
    for topic <- @topics, do: Phoenix.PubSub.subscribe(@pubsub, topic)
    load_all()
    {:ok, %{}}
  end

  @impl true
  def handle_call({:put, site_id, language, key, value}, _from, state) do
    keep(site_id, language, key, value)
    {:reply, :ok, state}
  end

  def handle_call(:refresh, _from, state) do
    load_all()
    {:reply, :ok, state}
  end

  # TAKES THE ROW OFF THE BROADCAST, as `SettingsState` does and for its reasons: this process owns no
  # sandbox connection under test, and a query here would put every render in the system behind it.
  # The notification already carries the row as Ash just wrote it.
  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "translation:updated",
          payload: %Ash.Notifier.Notification{
            data: %{language: language, key: key, value: value} = data
          }
        },
        state
      ) do
    keep(Map.get(data, :site_id), language, key, value)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "translation:destroyed",
          payload: %Ash.Notifier.Notification{data: %{language: language, key: key} = data}
        },
        state
      ) do
    :ets.delete(@table, {Map.get(data, :site_id), language, key})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # AN EMPTIED TRANSLATION LEAVES THE CACHE. Clearing a value in the admin means "show the key again",
  # and a stale entry left behind would keep showing the old word.
  defp keep(site_id, language, key, value) when value in [nil, ""],
    do: :ets.delete(@table, {site_id, language, key})

  defp keep(site_id, language, key, value) do
    parsed =
      case MishkaCmsCore.Runtime.Message.parse(value) do
        {:ok, parsed} -> parsed
        :error -> nil
      end

    :ets.insert(@table, {{site_id, language, key}, value, parsed})
  end

  defp load_all do
    :ets.delete_all_objects(@table)

    MishkaCmsCore.Runtime.Translation
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(not is_nil(value))
    |> Ash.Query.select([:site_id, :language, :key, :value])
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.each(&keep(&1.site_id, &1.language, &1.key, &1.value))
  end
end
