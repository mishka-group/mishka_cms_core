# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Provider do
  @moduledoc """
  A media store: one module that is a `mishka_installer` plugin on the `"media:providers"` event
  and implements the callbacks below. Each site picks the store for its new uploads on the
  settings page's Media tab (`media.provider`); a site that picked none uses the deployment's
  default, `config :mishka_cms_core, :media_provider, "local"`.

      defmodule MyExtension.Media.Store do
        use MishkaCmsCore.Runtime.Media.Provider, id: "my_store", label: "My store"

        @impl true
        def settings, do: [secret("media.my_store.token", gettext_noop("Access token"))]

        @impl true
        def ready?(site_id), do: is_binary(Settings.secret("media.my_store.token", site_id))

        @impl true
        def put(site_id, key, path, content_type, opts), do: ...
        # head/3, stream/3 and delete/3 the same way, presign/3 if the store can sign a link
      end

  Supervise the module in the extension's application, like any other plugin. `use` adds the
  plugin half (the `"media:providers"` registration, see `MishkaCmsCore.ProviderRegistry`) and
  `secret/3`, which builds a provider setting the way the core's are built.

  ## Settings

  `settings/0` declares the provider's own fields, shown on the Media tab under the provider
  select while the provider is the one chosen. Each site sets its own (`scope: :site`). A key is a
  `:secret` setting; read it with `MishkaCmsCore.Settings.secret/2`, never `get/3`.

  ## Objects

  Every object callback is given the site it works for, so a provider can keep one bucket, one
  account or one set of keys per site. The server supplies the key, relative to the store, and
  the path of an inspected file. A missing object answers `{:error, :not_found}` on read and `:ok`
  on delete. Other failures answer `{:error, reason}` without credentials or a response body.
  Ranges include both ends (`MishkaCmsCore.Runtime.Media.Range` reads a request's `Range`
  header into one). Providers keep objects private: public addresses and permissions belong to
  the CMS.

  Callers go through `put/6`, `head/4`, `stream/4`, `delete/4` and `presign/4` of this module,
  never the provider's own functions, so every call is measured.

  ## A store of the caller's own

  Media calls pass no `:store` option: the object lives where the site's Media tab says. A part
  of the CMS that keeps private files of its own, with its own per-site settings, passes them as
  `store:` in `opts` of every call, and the provider uses them instead. What a `:store` holds is
  the provider's (`MishkaCmsCore.Runtime.Media.Providers.Local`: `root:`;
  `MishkaCmsCore.Runtime.Media.Providers.S3`: the options of its `options/1`). Either way the
  key starts with the site's id, so one site's call never reaches another site's objects.

  ## A link the browser fetches

  `c:presign/3` is optional: a store that can sign a short-lived address, which a browser fetches
  without credentials, answers `{:ok, url}`; `opts` carry `:expires_in` (seconds) and
  `:filename` (sent as the download's name). A store without it answers `{:error, :unsupported}`
  through `presign/4`, and the caller serves the bytes itself (`stream/4`).

  ## Telemetry

    * `[:mishka_cms, :media, :storage, :start | :stop | :exception]`, a span around every object
      call. Metadata: `:provider` (its id), `:operation` (`:put`, `:head`, `:stream` or
      `:delete`, `:presign`) and `:site_id`; `:stop` adds `:outcome`, `:ok` or the error's reason when it is
      an atom (`:not_found`, `:unavailable`), else `:error`. `:stream` measures opening the read,
      not the bytes sent after it.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.{ProviderRegistry, Settings}

  @event "media:providers"
  @provider_key "media.provider"
  @storage_event [:mishka_cms, :media, :storage]

  @type site_id :: String.t()

  @doc "The provider's id, stored in `media.provider` and on every media row it stores."
  @callback id() :: String.t()

  @doc "The name on the settings page, as a `gettext_noop/1` msgid."
  @callback label() :: String.t()

  @doc "The provider's own setting definitions (`MishkaCmsCore.Settings.define/3`)."
  @callback settings() :: [Settings.definition()]

  @doc "Whether `site_id` has everything this provider needs to store a file."
  @callback ready?(site_id()) :: boolean()

  @doc "Stores the file at `path` under `key` for `site_id`, with its content type."
  @callback put(site_id(), String.t(), Path.t(), String.t(), keyword()) :: :ok | {:error, term()}

  @doc "The size in bytes of the object `key` of `site_id`."
  @callback head(site_id(), String.t(), keyword()) :: {:ok, non_neg_integer()} | {:error, term()}

  @doc "The bytes of the object `key` of `site_id`; `opts[:range]` is `{first, last}`."
  @callback stream(site_id(), String.t(), keyword()) :: {:ok, Enumerable.t()} | {:error, term()}

  @doc "Removes the object `key` of `site_id`. A missing object is `:ok`."
  @callback delete(site_id(), String.t(), keyword()) :: :ok | {:error, term()}

  @doc "A short-lived address of the object `key` of `site_id` that a browser fetches as it is."
  @callback presign(site_id(), String.t(), keyword()) :: {:ok, String.t()} | {:error, term()}

  @doc "Whether the provider is offered on this installation. Every provider is, unless it says not."
  @callback offered?() :: boolean()

  @optional_callbacks offered?: 0, presign: 3

  @doc false
  defmacro __using__(opts) do
    id = Keyword.fetch!(opts, :id)
    label = Keyword.fetch!(opts, :label)
    priority = Keyword.get(opts, :priority, 50)

    quote do
      use MishkaCmsCore.ProviderRegistry,
        event: "media:providers",
        priority: unquote(priority)

      use Gettext, backend: MishkaCmsCore.Gettext

      @behaviour MishkaCmsCore.Runtime.Media.Provider

      alias MishkaCmsCore.Settings

      import MishkaCmsCore.Runtime.Media.Provider,
        only: [secret: 3, secret: 2, setting: 4, setting: 3]

      @impl MishkaCmsCore.Runtime.Media.Provider
      def id, do: unquote(id)

      @impl MishkaCmsCore.Runtime.Media.Provider
      def label, do: unquote(label)
    end
  end

  @doc "Event a provider plugin listens on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The setting a site picks its provider with: `#{inspect(@provider_key)}`."
  @spec setting_key() :: String.t()
  def setting_key, do: @provider_key

  @doc """
  The provider a site uses until it picks one: `"local"` unless the deployment says otherwise
  (`config :mishka_cms_core, :media_provider`).
  """
  @spec default() :: String.t()
  def default, do: Application.get_env(:mishka_cms_core, :media_provider, "local")

  @doc "Every registered provider module, the first of each id."
  @spec all() :: [module()]
  def all, do: ProviderRegistry.all(@event, __MODULE__)

  @doc "The providers this installation offers on the settings page."
  @spec offered() :: [module()]
  def offered, do: ProviderRegistry.offered(@event, __MODULE__)

  @doc "The offered provider registered under `id`."
  @spec fetch(String.t() | nil) :: {:ok, module()} | {:error, :unknown_provider | :cannot_run}
  def fetch(id), do: ProviderRegistry.fetch(@event, __MODULE__, id)

  @doc """
  Answers the store a site's new uploads go to, picked on its Media tab: `{:ok, module}`, or
  `{:error, reason}`: `:unknown_provider` (its plugin is gone), `:cannot_run` (the providers'
  plugins cannot run) or `:not_ready` (missing what it needs, such as its bucket or key).
  """
  @spec for_site(site_id()) :: {:ok, module()} | {:error, atom()}
  def for_site(site_id) do
    with {:ok, provider} <- @provider_key |> Settings.get_own(default(), site_id) |> fetch() do
      if provider.ready?(site_id), do: {:ok, provider}, else: {:error, :not_ready}
    end
  end

  @doc """
  The settings the Media tab shows for storage: which provider a site uses, how long browsers
  may keep a file (`MishkaCmsCore.Runtime.Media.CacheControl`), then every offered provider's own, each drawn only while its provider is the one chosen
  (`MishkaCmsCore.Settings.shown_when/3`). Part of `MishkaCmsCore.Settings`' core definitions.
  """
  @spec settings() :: [Settings.definition()]
  def settings do
    providers = offered()

    [
      Settings.define(@provider_key, :select,
        default: default(),
        category: "media",
        group: gettext_noop("Storage"),
        scope: :site,
        reset: false,
        label: gettext_noop("Where new files are stored"),
        description:
          gettext_noop(
            "Files uploaded from now on go here. Files already in the library stay where they were stored, and are still read from there."
          ),
        options: Enum.map(providers, &{&1.label(), &1.id()})
      ),
      MishkaCmsCore.Runtime.Media.CacheControl.definition()
    ] ++
      Enum.flat_map(providers, fn provider ->
        Enum.map(provider.settings(), &Settings.shown_when(&1, @provider_key, provider.id()))
      end)
  end

  @doc """
  A provider's secret field: a `:secret` setting on the Media tab, under the Storage group, that
  each site sets for itself. `opts` are `MishkaCmsCore.Settings.define/3`'s.
  """
  @spec secret(String.t(), String.t(), keyword()) :: Settings.definition()
  def secret(key, label, opts \\ []), do: setting(key, :secret, label, opts)

  @doc """
  A provider's field of `type` on the Media tab, under the Storage group, set per site. It is kept
  out of Reset to Defaults (`reset: false`), as a site's stored files are read through it.
  """
  @spec setting(String.t(), atom(), String.t(), keyword()) :: Settings.definition()
  def setting(key, type, label, opts \\ []) do
    Settings.define(
      key,
      type,
      Keyword.merge(
        [
          label: label,
          category: "media",
          group: gettext_noop("Storage"),
          scope: :site,
          source: :plugin,
          reset: false
        ],
        opts
      )
    )
  end

  @doc "Stores a file through `provider` (`c:put/5`), measured."
  @spec put(module(), site_id(), String.t(), Path.t(), String.t(), keyword()) ::
          :ok | {:error, term()}
  def put(provider, site_id, key, path, type, opts \\ []),
    do: span(provider, :put, site_id, fn -> provider.put(site_id, key, path, type, opts) end)

  @doc "An object's size through `provider` (`c:head/3`), measured."
  @spec head(module(), site_id(), String.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def head(provider, site_id, key, opts \\ []),
    do: span(provider, :head, site_id, fn -> provider.head(site_id, key, opts) end)

  @doc "An object's bytes through `provider` (`c:stream/3`), measured up to the open read."
  @spec stream(module(), site_id(), String.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, term()}
  def stream(provider, site_id, key, opts),
    do: span(provider, :stream, site_id, fn -> provider.stream(site_id, key, opts) end)

  @doc "Removes an object through `provider` (`c:delete/3`), measured."
  @spec delete(module(), site_id(), String.t(), keyword()) :: :ok | {:error, term()}
  def delete(provider, site_id, key, opts \\ []),
    do: span(provider, :delete, site_id, fn -> provider.delete(site_id, key, opts) end)

  @doc """
  A short-lived address of an object through `provider` (`c:presign/3`), measured, or
  `{:error, :unsupported}` for a store that serves its objects only through the CMS.
  """
  @spec presign(module(), site_id(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def presign(provider, site_id, key, opts) do
    case Code.ensure_loaded?(provider) and function_exported?(provider, :presign, 3) do
      true -> span(provider, :presign, site_id, fn -> provider.presign(site_id, key, opts) end)
      false -> {:error, :unsupported}
    end
  end

  defp span(provider, operation, site_id, fun) do
    meta = %{provider: provider.id(), operation: operation, site_id: site_id}

    :telemetry.span(@storage_event, meta, fn ->
      result = fun.()
      {result, Map.put(meta, :outcome, outcome(result))}
    end)
  end

  defp outcome(:ok), do: :ok
  defp outcome({:ok, _value}), do: :ok
  defp outcome({:error, reason}) when is_atom(reason), do: reason
  defp outcome(_other), do: :error
end
