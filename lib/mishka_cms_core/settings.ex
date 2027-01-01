# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Settings do
  @moduledoc """
  CMS settings — one module for the whole subject: reading and writing values, plus the registry of
  declared settings the admin page renders.

  ## Reading & writing

  Reads come from the ETS cache (`MishkaCmsCore.Runtime.States.SettingsState`) — lock-free, safe on
  every request; writes go to the durable `MishkaCmsCore.Runtime.Setting` resource and refresh the
  cache. Scalars are stored wrapped as `%{"value" => term}`. Settings are multitenant: a `site_id` of
  `nil` is the GLOBAL value (shared by every site), a `site_id` is that site's override, and a site
  read resolves **site value → global → default**.

      Settings.get("cms.offline", false)                 # global read
      Settings.get("site.title", "MishkaCMS", site_id)   # site value, falling back to global
      Settings.put("cms.offline", true)                  # global write
      Settings.put("site.title", "Acme", site_id: id)    # per-site write

  `put/3` is the trusted infra path — boot seeding and plugin registration, where there is no user
  to speak for — and it skips authorization, multitenancy and the master check together. Anything
  an admin typed goes through `put_as/4` instead, which routes to the resource's own `:set` /
  `:master_set` action with the actor attached, so `MishkaCmsCore.Runtime.Setting`'s policies decide
  which site's row they may touch.

  `put/3` holds the resource's PubSub notifications back (`return_notifications?: true`), refreshes
  the cache, and only then sends them. The order matters: subscribers of `"setting:updated"` react by
  reading the cache, so announcing the write first hands every one of them the value it replaced.

  ## Declared settings (the registry)

  A *definition* is a plain map (see `define/3`) describing a key, its input type, default, and where
  it shows on the settings page. `load_definitions/0` runs once at boot: it aggregates definitions
  from three sources, caches them in `:persistent_term`, and seeds any missing default into the store.
  A stored default follows its declaration: when the declared default changes, the row nobody has
  written since it was seeded takes the new one, and a value somebody saved stays.

    1. **Core** — `core_definitions/0` below.
    2. **Extensions** — modules listed in `config :mishka_cms, :settings_providers`, each exporting a
       `definitions/0` returning a list of `define/3` maps:

           # config/config.exs
           config :mishka_cms, :settings_providers, [MishkaBlog.Settings]

           defmodule MishkaBlog.Settings do
             def definitions do
               [MishkaCmsCore.Settings.define("blog.posts_per_page", :integer,
                  default: 10, category: "blog", source: :extension, label: "Posts per page")]
             end
           end

    3. **Runtime plugins** — anything answering the `settings:register` mishka_installer hook
       (`Hook.call("settings:register", %{definitions: [...]})`).

  A definition declared with `match: :prefix` names no key of its own: it covers every key that
  starts with its `key` and that no definition names exactly, and only its `:permission` and
  `:written_by` are read — what writing such a key takes (`write_permission/1`) and whether a master
  alone writes it (`master_writes?/2`). It is how an extension gates the keys it
  writes for itself, a switch or a saved preset per site, without declaring each one. It is never
  seeded, listed or drawn on the settings page.

  ## Secrets

  A `:secret` setting (a provider's API key) is stored sealed with the endpoint's
  `secret_key_base` (`Phoenix.Token.encrypt/4`), so the row, the cache, the `"setting:updated"`
  broadcast and the `cms_core:setting:after_*` plugin hooks carry only the sealed text. `get/3` hands
  back that sealed text; `secret/2` opens it, and `secret_hint/2` gives the last four characters for
  the settings page, which never draws a stored secret into a field. `seal/2` and `open/2` are the
  same sealing for an extension's own rows, each use under a purpose of its own. Rotating `secret_key_base`
  makes stored secrets unreadable, and they are entered again.

  See `MishkaCmsCore.Runtime.Setting` and `MishkaCmsCore.Runtime.States.SettingsState`.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.{SettingsState, SiteState}

  require Ash.Query
  require Logger

  @definitions_key {__MODULE__, :definitions}

  @definition_defaults %{
    default: nil,
    label: nil,
    description: nil,
    category: "general",
    group: nil,
    source: :core,
    scope: :global,
    editable?: true,
    options: [],
    min: nil,
    max: nil,
    attention_on_default: false,
    permission: nil,
    validate: nil,
    resolve: :override,
    global_label: nil,
    visible: true,
    collapsed: false,
    layout: nil,
    inverted: false,
    under: nil,
    trim: false,
    match: :exact,
    reset: true,
    written_by: :admin
  }

  @type input_type :: :string | :text | :boolean | :integer | :select | :list | :secret | :image
  @type scope :: :global | :site | :both | :master | :user
  @type definition :: %{
          optional(:shown_while) => String.t(),
          key: String.t(),
          type: input_type(),
          default: term(),
          label: String.t() | nil,
          description: String.t() | nil,
          category: String.t(),
          group: String.t() | nil,
          source: :core | :extension | :plugin,
          scope: scope(),
          editable?: boolean(),
          options: [term()] | (-> [map()]),
          min: integer() | nil,
          max: integer() | nil,
          attention_on_default: boolean(),
          permission: AccessPermissions.requirement() | [AccessPermissions.requirement()] | nil,
          validate: (term() -> boolean() | {:ok, term()} | :error | {:error, String.t()}) | nil,
          resolve: :override | :any | :own,
          global_label: String.t() | nil,
          visible: boolean() | (map() -> boolean()),
          collapsed: boolean(),
          layout: :table | nil,
          inverted: boolean(),
          under: String.t() | nil,
          trim: boolean(),
          match: :exact | :prefix,
          reset: boolean(),
          written_by: :admin | :master_on_master_site
        }

  @doc """
  Read a setting's scalar value from the RAM cache, or `default` if unset. With a `site_id` the read
  resolves the site's override first, then the global value, then `default`.
  """
  @spec get(String.t(), term(), term()) :: term()
  def get(key, default \\ nil, site_id \\ nil) do
    case SettingsState.get(site_id, key, :__unset__) do
      :__unset__ -> default
      %{"value" => value} -> value
      other -> other
    end
  end

  @doc """
  Whether a site is serving a holding page instead of itself.

  Takes a site struct, a site id, or `nil` for "no site resolved". Two ETS reads, no query.

      Settings.offline?(conn.assigns[:current_site])

  `cms.offline` is the one setting that does not resolve the usual way. Everywhere else a site's
  value replaces the global one; here the two are OR-ed, so a master switching every site off cannot
  be undone by a site switching itself on. A site's own value only ever adds to it.

  | global | site  | result  |
  |--------|-------|---------|
  | off    | off   | online  |
  | off    | on    | offline |
  | on     | off   | offline |
  | on     | unset | offline |
  """
  @spec offline?(map() | String.t() | nil) :: boolean()
  def offline?(site) do
    get("cms.offline", false) == true or own_offline?(site_id(site))
  end

  @doc """
  Which switches hold a site offline: `:global` for the one every site answers to, `:site` for the
  site's own. `[]` when it is online; `nil` asks about the global switch alone.

      Settings.offline_by(site)   # => [:global, :site]

  Two ETS reads, no query. `offline?/1` is `offline_by/1 != []`.
  """
  @spec offline_by(map() | String.t() | nil) :: [:global | :site]
  def offline_by(site) do
    held = [global: get("cms.offline", false) == true, site: own_offline?(site_id(site))]
    for {switch, true} <- held, do: switch
  end

  defp own_offline?(nil), do: false
  defp own_offline?(site_id), do: get_own("cms.offline", false, site_id) == true

  @doc """
  What each site itself set for a setting, as `%{site_id => value}`, from the RAM cache: one read for
  every site, for a page that shows them all at once. A site that set nothing of its own is not in
  it; `get(key, default)` is what it follows. A `:secret` is never listed, not even sealed:
  `{:error, :secret}`; one site's is opened with `secret/2`.

      Settings.per_site("site.languages")
      #=> %{"0199d0c0-0000-7000-8000-000000000001" => ["en", "de"]}
  """
  @spec per_site(String.t()) :: %{optional(String.t()) => term()} | {:error, :secret}
  def per_site(key) do
    case definition(key) do
      %{type: :secret} -> {:error, :secret}
      _readable -> own_values(key)
    end
  end

  @doc """
  The sites that set a setting themselves, as a `MapSet` of their ids, from the RAM cache in one
  read. It names a `:secret`'s sites too and hands out nothing else: the value is neither opened nor
  returned, so a page that lists every site says "set" or "not set" with it.

      Settings.sites_with_own("site.name")
      #=> MapSet.new(["0199d0c0-0000-7000-8000-000000000001"])
  """
  @spec sites_with_own(String.t()) :: MapSet.t(String.t())
  def sites_with_own(key) do
    for {site_id, value} <- own_values(key),
        value not in [nil, ""] or not match?(%{type: :secret}, definition(key)),
        into: MapSet.new(),
        do: site_id
  end

  @doc """
  Whether a `:secret` setting holds something for `site_id` the way it resolves (`resolved/3`),
  without opening or returning it. A secret sealed under an older server key counts as set;
  `secret_hint/2`, which opens it, tells the two apart.
  """
  @spec secret_set?(String.t(), String.t() | nil) :: boolean()
  def secret_set?(key, site_id), do: resolved(key, nil, site_id) not in [nil, ""]

  defp own_values(key) do
    key
    |> SettingsState.per_site()
    |> Map.new(fn
      {site_id, %{"value" => value}} -> {site_id, value}
      {site_id, value} -> {site_id, value}
    end)
  end

  @doc """
  A site's own value for a setting, or `default` when the site holds none. Unlike `get/3` it never
  falls back to the global value — it is what the site itself set. `nil` for the site is the
  installation's own value: the global one.
  """
  @spec get_own(String.t(), term(), String.t() | nil) :: term()
  def get_own(key, default, nil), do: get(key, default)

  def get_own(key, default, site_id) when is_binary(site_id) do
    case SettingsState.get_own(site_id, key, :__unset__) do
      :__unset__ -> default
      %{"value" => value} -> value
      other -> other
    end
  end

  @doc """
  A setting's value for `site_id` the way its definition resolves it: the scope's own value for
  `resolve: :own` (see `get_own/3`), else `get/3`'s site → global → default.
  """
  @spec resolved(String.t(), term(), String.t() | nil) :: term()
  def resolved(key, default, site_id) do
    case definition(key) do
      %{resolve: :own} -> get_own(key, default, site_id)
      _other -> get(key, default, site_id)
    end
  end

  @doc """
  A `:secret` setting opened for `site_id`, resolved like `resolved/3`; `nil` when none is stored or
  it cannot be opened. See "Secrets" above.
  """
  @spec secret(String.t(), String.t() | nil) :: String.t() | nil
  def secret(key, site_id) do
    case resolved(key, nil, site_id) do
      sealed when is_binary(sealed) and sealed != "" -> open(sealed)
      _none -> nil
    end
  end

  @doc """
  What the settings page may say about a stored `:secret` for `site_id`: its last four characters;
  `:unreadable` when one is stored but was sealed under another `SECRET_KEY_BASE` — the server's key
  changed since — so it must be typed again; `nil` when none is stored.
  """
  @spec secret_hint(String.t(), String.t() | nil) :: String.t() | :unreadable | nil
  def secret_hint(key, site_id) do
    case resolved(key, nil, site_id) do
      sealed when is_binary(sealed) and sealed != "" ->
        case open(sealed) do
          nil -> :unreadable
          value -> String.slice(value, -4, 4)
        end

      _none ->
        nil
    end
  end

  @secret_salt "mishka settings secret"

  @doc """
  `value` sealed with the endpoint's `secret_key_base` (`Phoenix.Token.encrypt/4`), the way a
  `:secret` setting is stored; `nil` for a blank value. `purpose` keeps one use's sealed text from
  being opened as another's: an extension that keeps a secret on its own rows (a connection's
  token, a webhook's key) seals it under a purpose of its own and opens it with the same one.

      sealed = Settings.seal(token, "my_extension connection")
      Settings.open(sealed, "my_extension connection") #=> token

  Rotating `secret_key_base` makes every sealed text unreadable; it is typed again.
  """
  @spec seal(String.t() | nil, String.t()) :: String.t() | nil
  def seal(value, purpose \\ @secret_salt)

  def seal(value, purpose) when is_binary(value) and value != "",
    do: Phoenix.Token.encrypt(endpoint(), purpose, value)

  def seal(_blank, _purpose), do: nil

  @doc """
  A text sealed by `seal/2` under `purpose`, opened; `nil` when there is none, it was sealed under
  another purpose, or the server's `secret_key_base` changed since.
  """
  @spec open(String.t() | nil, String.t()) :: String.t() | nil
  def open(sealed, purpose \\ @secret_salt)

  def open(sealed, purpose) when is_binary(sealed) and sealed != "" do
    case Phoenix.Token.decrypt(endpoint(), purpose, sealed, max_age: :infinity) do
      {:ok, value} when is_binary(value) -> value
      _unreadable -> nil
    end
  end

  def open(_none, _purpose), do: nil

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)

  defp site_id(%{id: id}), do: id
  defp site_id(id) when is_binary(id), do: id
  defp site_id(_none), do: nil

  @doc """
  Creates or updates a setting (durable), refreshes the RAM cache from the committed row, and notifies
  plugins via the `cms_core:setting:after_master_set` hook. Options: `:site_id` (default `nil` ⇒
  global; a uuid ⇒ that site's override), `:category` (default `"general"`), `:source`
  (`:core` | `:extension` | `:plugin`, default `:core`), `:description`, `:editable?` (default
  `true`). Returns `{:ok, value}` or `{:error, changeset}`.
  """
  @spec put(String.t(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  def put(key, value, opts \\ []) do
    params = params(key, value, opts, Keyword.get(opts, :site_id))

    Setting
    |> Ash.Changeset.for_create(:master_set, params, authorize?: false)
    |> commit(value)
  end

  @doc """
  Writes a setting **as a user**, through the resource's own tenant/master action with the actor
  attached and authorization ON — the path every admin-facing editor takes. `put/3` stays the
  trusted infra path (boot seeding, plugin registration) and deliberately skips all three of
  authorization, multitenancy and the master check; this one skips none of them.

  A master (`site_id` nil) writes the global row or any site's, via `:master_set`. A tenant writes
  its own site's row via `:set`, and naming a different site is refused by the resource's policies
  rather than clamped here — the caller finds out it asked for something it may not have, instead
  of quietly getting something else. `opts` are `put/3`'s, where `:site_id` names the target row
  (a tenant omitting it means its own site).

  Returns `{:ok, value}` or `{:error, reason}`; anything without a `:site_id` key — `nil` included —
  is `{:error, :no_actor}`, never a silent write.
  """
  @spec put_as(map(), String.t(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  def put_as(actor, key, value, opts \\ [])

  def put_as(%{site_id: nil} = actor, key, value, opts) do
    params = params(key, value, opts, Keyword.get(opts, :site_id))

    Setting
    |> Ash.Changeset.for_create(:master_set, params, actor: actor, tenant: nil)
    |> commit(value)
  end

  def put_as(%{site_id: actor_site} = actor, key, value, opts) do
    Setting
    |> Ash.Changeset.for_create(:set, params(key, value, opts, :omit),
      actor: actor,
      tenant: Keyword.get(opts, :site_id) || actor_site
    )
    |> commit(value)
  end

  def put_as(_actor, _key, _value, _opts), do: {:error, :no_actor}

  @doc """
  Removes `site_id`'s own value of `key` **as a user**, so the site reads the global value again
  (or the default, for a setting with no global value), through the resource's own destroy actions
  with the actor attached: a master's `:master_destroy` on any site, a site admin's `:destroy` on
  their own. The policies decide as they do for `put_as/4`. A site that holds no value of its own
  is `{:ok, nil}` and nothing is written.
  """
  @spec delete_as(map(), String.t(), String.t()) :: {:ok, nil} | {:error, term()}
  def delete_as(%{site_id: actor_site} = actor, key, site_id) when is_binary(site_id) do
    Setting
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(key == ^key and site_id == ^site_id)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, nil} -> {:ok, nil}
      {:ok, row} -> destroy(row, actor, actor_site)
      {:error, _} = error -> error
    end
  end

  def delete_as(_actor, _key, _site_id), do: {:error, :no_actor}

  defp destroy(row, actor, nil),
    do: row |> Ash.Changeset.for_destroy(:master_destroy, %{}, actor: actor) |> removed(row)

  defp destroy(row, actor, _site),
    do:
      row
      |> Ash.Changeset.for_destroy(:destroy, %{}, actor: actor, tenant: row.site_id)
      |> removed(row)

  defp removed(changeset, row) do
    case Ash.destroy(changeset, return_notifications?: true) do
      {:ok, notifications} ->
        SettingsState.refresh_key(row.site_id, row.key)
        Ash.Notifier.notify(notifications)
        {:ok, nil}

      {:error, _} = error ->
        error
    end
  end

  defp params(key, value, opts, site_id) do
    %{
      key: key,
      value: %{"value" => stored(definition(key), value)},
      category: Keyword.get(opts, :category, "general"),
      source: Keyword.get(opts, :source, :core),
      description: Keyword.get(opts, :description),
      editable?: Keyword.get(opts, :editable?, true)
    }
    |> then(&if site_id == :omit, do: &1, else: Map.put(&1, :site_id, site_id))
  end

  defp stored(%{type: :secret}, value), do: seal(value)
  defp stored(_definition, value), do: value

  defp commit(changeset, value) do
    changeset
    |> Ash.create(return_notifications?: true)
    |> case do
      {:ok, setting, notifications} ->
        SettingsState.refresh_key(setting.site_id, setting.key)
        Ash.Notifier.notify(notifications)
        {:ok, value}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Read a PER-USER preference (`:user` scope) — a value only that user sees, stored under a
  user-namespaced key so it never touches the site/global value. `default` when unset.
  """
  @spec get_user(String.t(), term(), term()) :: term()
  def get_user(key, user_id, default \\ nil), do: get(user_key(key, user_id), default)

  @doc "Write a per-user preference (see `get_user/3`). Returns `{:ok, value}` | `{:error, changeset}`."
  @spec put_user(String.t(), term(), term()) :: {:ok, term()} | {:error, term()}
  def put_user(key, value, user_id),
    do: put(user_key(key, user_id), value, category: "preferences", source: :core)

  defp user_key(key, user_id), do: "#{key}::u::#{user_id}"

  @doc """
  Whether `user` may see something that declares a `:permission` — a setting definition, or anything
  else carrying the field, such as a dashboard widget's descriptor.

  One entry or a list of them, where holding ANY is enough — a name, or `{:under, prefix}` for
  anyone holding anything under `prefix` (`MishkaCmsCore.Accounts.Checks.AccessPermissions`). `nil`
  and `[]` gate nothing and mean everyone who got this far. Nobody (a `nil` user) is never
  permitted, whatever is declared — an absent user is not an anonymous one with open access.
  """
  @spec permitted?(map(), map() | nil) :: boolean()
  def permitted?(%{permission: permission}, user) do
    case List.wrap(permission) do
      [] -> !is_nil(user)
      required -> AccessPermissions.match?(user, %{}, permissions: required)
    end
  end

  def permitted?(_declaration, user), do: !is_nil(user)

  @doc """
  What writing a setting takes, as a list where holding ANY entry is enough: the `:permission` its
  definition declares, or `admin:dashboard:setting` when it declares none. Takes a definition, or a
  key. A key no definition names takes what the longest `match: :prefix` definition it starts with
  declares, and `admin:dashboard:setting` when none covers it either — so a key an uninstalled
  extension used to gate takes the setting area, which fails closed.

      Settings.write_permission("site.title")  #=> ["admin:dashboard:setting"]

      # with Settings.define("acme.", :string, match: :prefix, permission: ["x"]) registered
      Settings.write_permission("acme.k")      #=> ["x"]
  """
  @spec write_permission(definition() | map() | String.t() | nil) :: [
          AccessPermissions.requirement()
        ]
  def write_permission(%{permission: permission}) when permission not in [nil, []],
    do: List.wrap(permission)

  def write_permission(%{}), do: ["admin:dashboard:setting"]

  def write_permission(key) when is_binary(key) do
    case definition(key) || covering_definition(key) do
      nil -> write_permission(%{})
      definition -> write_permission(definition)
    end
  end

  def write_permission(_no_key), do: write_permission(%{})

  @doc """
  Whether a master alone writes the setting on `site_id`: one declared
  `written_by: :master_on_master_site`, on the master site. Takes a definition, or a key, which is
  looked up as `write_permission/1` does: by its own definition, else by the longest
  `match: :prefix` one it starts with.

      Settings.master_writes?("mailer.provider", master_site_id)  #=> true
      Settings.master_writes?("mailer.provider", another_site_id) #=> false
  """
  @spec master_writes?(definition() | map() | String.t() | nil, String.t() | nil) :: boolean()
  def master_writes?(%{written_by: :master_on_master_site}, site_id),
    do: SiteState.master_site?(site_id)

  def master_writes?(key, site_id) when is_binary(key),
    do: master_writes?(definition(key) || covering_definition(key), site_id)

  def master_writes?(_definition, _site_id), do: false

  @doc """
  `definition`, a master's alone to write on the master site (`master_writes?/2`) whatever it
  declares. For settings somebody else declares and the masters' sign-in reads: every sign-in
  provider's, captcha's and email provider's own fields pass through it, so none has to say so and
  none can say otherwise.
  """
  @spec by_master(definition()) :: definition()
  def by_master(definition), do: Map.put(definition, :written_by, :master_on_master_site)

  # A DEFINITION REGISTERED SINCE THE LAST LOAD. Definitions are loaded at boot, and a plugin can
  # finish registering after that (the settings page loads them again on every mount for the same
  # reason), so a key no stored definition covers asks the sources once more before it falls back to
  # the setting area. Only a write the stored ones would refuse pays for that.
  defp covering_definition(key) do
    case covering(prefixes(), key) do
      nil -> declared_since(key)
      definition -> definition
    end
  end

  # Longest first, so the first that matches is the longest.
  defp covering(prefixes, key), do: Enum.find(prefixes, &String.starts_with?(key, &1.key))

  defp declared_since(key) do
    {exact, prefixes} = split(declared())
    {index, ordered, stored} = store()
    if prefixes != stored, do: :persistent_term.put(@definitions_key, {index, ordered, prefixes})

    exact
    |> Enum.reverse()
    |> Enum.find(&(&1.key == key))
    |> Kernel.||(covering(prefixes, key))
  end

  @doc """
  Whether `user` may write the setting `definition` declares (`write_permission/1`). A definition of
  `scope: :user` is the user's own preference, and is theirs to write whenever they may see it
  (`permitted?/2`).
  """
  @spec writable?(definition(), map() | nil) :: boolean()
  def writable?(%{scope: :user} = definition, user), do: permitted?(definition, user)

  def writable?(definition, user),
    do: AccessPermissions.match?(user, %{}, permissions: write_permission(definition))

  @doc """
  Coerces a submitted value against the definition that declared it — the one gate both editors go
  through, so a number typed on the settings page and the same number picked in a dashboard card's
  gear are bounded identically.

  `:integer` parses and clamps to the definition's `:min`/`:max`; `:boolean` reads the form's
  `"on"`/`"true"` (and a missing checkbox as `false`); `:select` must name one of the declared
  `:options`, given either as bare values or `{label, value}` pairs; `:string`/`:text` take any
  binary; `:list` takes a list of strings or the comma-separated text the settings page sends, each
  entry trimmed and blanks and repeats dropped. Anything else — an unparsable number, a value off a
  select's list, a list holding something other than strings, an unknown type — is `:error`, and so
  is a value of the right type that the definition's `:validate` answers `false` for. A
  `:validate` that refuses with `{:error, sentence}` is answered `{:error, sentence}`, so the
  settings page says why under the field. Nothing is coerced to a silent zero or nil: a value that
  cannot be trusted is refused and the caller decides what to tell the admin.
  """
  @spec cast(definition() | map(), term()) :: {:ok, term()} | :error | {:error, String.t()}
  def cast(definition, value) do
    with {:ok, cast} <- cast_type(definition, trimmed(definition, value)),
         do: validated(definition, cast)
  end

  defp trimmed(%{trim: true}, value) when is_binary(value), do: String.trim(value)
  defp trimmed(_definition, value), do: value

  defp validated(%{validate: validate}, value) when is_function(validate, 1) do
    case validate.(value) do
      true -> {:ok, value}
      {:ok, stored} -> {:ok, stored}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      _refused -> :error
    end
  end

  defp validated(_definition, value), do: {:ok, value}

  defp cast_type(%{type: :integer} = definition, value) do
    case to_integer(value) do
      {:ok, number} -> {:ok, clamp(number, Map.get(definition, :min), Map.get(definition, :max))}
      :error -> :error
    end
  end

  defp cast_type(%{type: :boolean}, value), do: {:ok, value in [true, "true", "on"]}

  defp cast_type(%{type: :select} = definition, value)
       when is_binary(value) or is_atom(value) or is_number(value) do
    definition
    |> options()
    |> Enum.find_value(:error, &(to_string(&1) == to_string(value) and {:ok, &1}))
  end

  defp cast_type(%{type: type}, value) when type in [:string, :text] and is_binary(value),
    do: {:ok, value}

  defp cast_type(%{type: :secret}, value) when is_binary(value), do: {:ok, String.trim(value)}

  # A picture: a path on the site (`/uploads/…`, `/images/…`) or an `http(s)://` address; empty
  # for none.
  defp cast_type(%{type: :image}, value) when is_binary(value) do
    value = String.trim(value)

    cond do
      value == "" -> {:ok, ""}
      MishkaCmsCore.Runtime.OriginValidator.site_path?(value) -> {:ok, value}
      MishkaCmsCore.Runtime.OriginValidator.web_url?(value) -> {:ok, value}
      true -> :error
    end
  end

  defp cast_type(%{type: :list}, value) when is_binary(value),
    do: cast_type(%{type: :list}, String.split(value, ","))

  defp cast_type(%{type: :list}, value) when is_list(value) do
    case Enum.all?(value, &is_binary/1) do
      true -> {:ok, value |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()}
      false -> :error
    end
  end

  defp cast_type(_definition, _value), do: :error

  defp to_integer(value) when is_integer(value), do: {:ok, value}

  defp to_integer(value) when is_binary(value) do
    case value |> String.trim() |> Integer.parse() do
      {number, ""} -> {:ok, number}
      _other -> :error
    end
  end

  defp to_integer(_value), do: :error

  defp clamp(number, min, _max) when is_integer(min) and number < min, do: min
  defp clamp(number, _min, max) when is_integer(max) and number > max, do: max
  defp clamp(number, _min, _max), do: number

  defp options(%{options: options}) when is_list(options) do
    Enum.map(options, fn
      {_label, value} -> value
      value -> value
    end)
  end

  defp options(_definition), do: []

  @doc "All GLOBAL settings as `%{key => scalar_value}` (from the RAM cache) — used for default seeding."
  @spec all_global() :: %{optional(String.t()) => term()}
  def all_global do
    SettingsState.all_global()
    |> Map.new(fn
      {key, %{"value" => value}} -> {key, value}
      {key, value} -> {key, value}
    end)
  end

  @doc """
  Builds a setting definition map. `opts`: `:default`, `:label`, `:description`, `:category`
  (default `"general"`, the settings-page TAB — usually the owning area/extension), `:group`
  (an optional sub-section HEADING within the tab, e.g. `"Notifications"`; nil = no heading),
  `:source` (`:core` | `:extension` | `:plugin`, default `:core`), `:scope`
  (`:global` one value for all sites, read-only to tenants | `:site` each tenant owns its own |
  `:both` a global default a site may override | `:master` global AND master-only, hidden from
  tenants; default `:global`), `:editable?` (default `true`), `:options` (choices for a `:select`, or for a `:string` a zero-arity
  function answering `%{id: value, label: label, sub: second_line}` maps, which the settings page
  offers as a list with a search, as `site.time_zone` does: `:validate` still decides what may be
  stored),
  `:attention_on_default` (default `false`) — set it when the default is only a placeholder an admin
  is expected to replace, and the settings page marks the tab with a red dot until they do —
  `:permission` (default `nil` = `admin:dashboard:setting`; one name or a list of them, where
  holding ANY is enough) — what writing the setting takes, and who sees it on the settings page, e.g.
  `"admin:dashboard:setting:deploy"`. A `:user` setting is seen by whoever holds its `:permission`
  (everyone when `nil`) and written by its user alone. A tab whose every setting is gated away
  disappears with them — and
  `:validate` (default `nil`), a one-argument function answering whether a value `cast/2` has
  already typed may be stored, for a rule the type alone does not hold — `true` or `false`, or
  `{:ok, value}` to store `value` in its place and `:error` to refuse, or `{:error, sentence}` to
  refuse with the sentence the settings page shows under the field (untranslated, the `errors`
  domain; `Mail.address/1` answers so for `mailer.from`): `site.languages` is a list of
  strings, only language codes, each stored as its canonical tag (`Languages.cast/1`) — `:resolve` (default `:override`, a site's value replaces the
  global one), set to `:any` for a boolean whose global and site values are OR-ed, as `cms.offline`'s
  are: a site's view then shows the site's own value and says when the global one holds it on, or
  `:own` for a value each scope sets for itself and never takes from the global one, as a site's
  email provider and its key are (read it with `resolved/3`) — and
  `:global_label` (default `nil`, the `:label` everywhere), the label in the Global view when it reads
  differently there — and `:visible` (default `true`), or `fn values -> boolean end` over the tab's
  values as the admin has them on screen (key → value, typed or saved), for a field that only means
  something beside another one's choice: a provider's keys while that provider is chosen. The
  settings page draws and saves it only while it holds; see `visible?/2` and `shown_when/3`.

  `:written_by` (default `:admin`, whoever holds the setting's `:permission`) set to
  `:master_on_master_site` makes the setting a master's alone on the master site, and a site admin's
  as usual on every other site. It is for a setting the masters' own sign-in reads from the master
  site, as its email provider and key are: a master sets it there, that site's admins see it
  read-only, and the `MishkaCmsCore.Runtime.Setting` policies refuse any other write
  (`master_writes?/2`). Once one definition of a key says so, or of a prefix it starts with, every
  other definition of that key says it too, so declaring the key again never hands it back.

  `:trim` (default `false`) strips the whitespace around a `:string` or `:text` before it is checked
  and stored.

  `:reset` (default `true`) set to `false` keeps the setting out of Reset to Defaults, on the settings
  page and in the `reset` action: a value that other records depend on, such as the bucket a site's
  stored files are read from, is only changed on its own.

  `:collapsed` (default `false`) makes the setting's `:group` an accordion on the settings page: a
  group with any shown setting that declares it is drawn as a closed `<details>` titled by the group,
  whatever its settings hold. It opens by itself only when the last save refused a value of one of
  its settings, so the message under the field is in view, and otherwise stays as the admin left it.
  It needs a `:group`, whose heading it becomes, and works for any tab, so an extension's optional
  settings can stay out of the way until they are used. The accordion stands where the group's first
  setting is declared:

      Settings.define("site.theme_color", :string,
        group: gettext_noop("App & home screen"), collapsed: true, default: "", scope: :site)

  `:layout` (default `nil`) set to `:table` draws the setting's `:group` as one table, a row per
  setting — for a group of switches read together, such as the ways of signing in. Like
  `:collapsed`, one setting declaring it is enough.

  `:under` (default `nil`), in a `:table` group, names the switch whose row the setting is drawn
  in, below that switch's description, rather than as a row of its own — a provider's keys under the
  provider. Pair it with `shown_when/3` on that switch to draw it only while the switch is on.

  `:inverted` (default `false`) draws a `:boolean` as its opposite: the switch is on while the stored
  value is `false`. A `*.closed` key reads as the way it closes, on while open, beside switches that
  are on while on.

  `:match` (default `:exact`) set to `:prefix` makes the definition cover every key that starts
  with `key` and that no exact definition names, the longest such prefix winning. Only its
  `:permission` and `:written_by` are read, as what writing one of those keys takes; it is never
  seeded, never listed
  by `definitions/0`, `definitions/1` or `definition/1`, and never drawn:

      Settings.define("acme.", :string, match: :prefix, permission: ["admin:dashboard:acme"])
  """
  @spec define(String.t(), input_type(), keyword()) :: definition()
  def define(key, type, opts \\ []) do
    @definition_defaults
    |> Map.merge(Map.new(opts))
    |> Map.merge(%{key: key, type: type})
  end

  @doc """
  Whether `definition` shows beside the tab's `values` (key → value): its `:visible`, `true` by
  default.
  """
  @spec visible?(definition() | map(), map()) :: boolean()
  def visible?(%{visible: visible}, values) when is_function(visible, 1),
    do: visible.(values) == true

  def visible?(%{visible: false}, _values), do: false
  def visible?(_definition, _values), do: true

  @doc """
  `definition`, shown only while the setting `key` holds `value` — and while its own `:visible`
  holds. How a provider's fields follow the provider select: each provider's settings pass through
  it, so no provider has to say so itself. `definition.shown_while` names `key`, so a list may keep
  the two together.

      Settings.shown_when(definition, "mailer.provider", "resend")
  """
  @spec shown_when(definition(), String.t(), term()) :: definition()
  def shown_when(definition, key, value) do
    own = Map.get(definition, :visible, true)
    shown? = &(holds?(&1[key], value) and visible?(%{visible: own}, &1))
    Map.merge(definition, %{visible: shown?, shown_while: key})
  end

  # A SWITCH ON SCREEN IS TEXT: a saved boolean reads `true`, the same switch as the form sends it
  # reads `"true"`, and both are the switch on.
  defp holds?(current, value) when is_boolean(value), do: current in [value, to_string(value)]
  defp holds?(current, value), do: current == value

  @doc """
  Aggregates every definition (core + config providers + the `settings:register` hook), caches them in
  `:persistent_term`, and seeds any missing default into the store. Run once at boot; returns the
  definitions.
  """
  @spec load_definitions() :: [definition()]
  def load_definitions do
    {declared, prefixes} = split(declared())
    index = Map.new(declared, &{&1.key, &1})

    ordered =
      declared
      |> Enum.map(& &1.key)
      |> Enum.uniq()
      |> Enum.map(&Map.fetch!(index, &1))

    {loaded, _ordered, _prefixes} = store()
    :persistent_term.put(@definitions_key, {index, ordered, prefixes})
    seed_defaults(ordered, loaded)
    ordered
  end

  defp declared,
    do: held_to_master(core_definitions() ++ provider_definitions() ++ plugin_definitions())

  # A KEY A MASTER WRITES STAYS A MASTER'S, whichever definition of it wins.
  defp held_to_master(definitions) do
    {prefixes, exact} =
      definitions
      |> Enum.filter(&match?(%{written_by: :master_on_master_site}, &1))
      |> Enum.split_with(&(Map.get(&1, :match) == :prefix))

    prefixes = Enum.map(prefixes, & &1.key)
    keys = MapSet.new(exact, & &1.key)

    Enum.map(definitions, fn %{key: key} = definition ->
      if key in keys or String.starts_with?(key, prefixes),
        do: by_master(definition),
        else: definition
    end)
  end

  # THE PREFIX DEFINITIONS APART, longest key first and one per key, the later declaration winning
  # as an exact one does. Stored beside the index and never in it, so nothing that lists, seeds or
  # draws definitions meets one.
  defp split(declared) do
    {prefixes, exact} = Enum.split_with(declared, &(Map.get(&1, :match) == :prefix))

    prefixes =
      prefixes
      |> Enum.reverse()
      |> Enum.uniq_by(& &1.key)
      |> Enum.sort_by(&String.length(&1.key), :desc)

    {exact, prefixes}
  end

  @doc """
  All registered definitions, in the order they were declared — core first, then config providers,
  then runtime plugins, each key keeping the position it was first declared at while a later
  redeclaration of the same key still wins on content.

  The order is the settings page's tab order, and `handle_params` falls back to the FIRST category
  when no tab is named, so it has to be stable. It was not: the registry was a plain map and this
  returned `Map.values/1`, so both the tab order and which tab opened by default were map iteration
  order — stable only by luck, and reshuffling as soon as enough definitions were registered.
  """
  @spec definitions() :: [definition()]
  def definitions, do: elem(store(), 1)

  defp prefixes, do: elem(store(), 2)

  @doc """
  A definition's `:label`, `:description`, `:group`, `:global_label` or option label, in the reader's
  language.

  Definitions are cached at boot, before anybody's language is known, so each holds its English
  words marked with `gettext_noop/1`, and the settings page translates them as it draws them. A text
  built from another is `{msgid, bindings}`, each binding translated in turn:

      Settings.text(gettext_noop("Theme"))                                   #=> "السمة"
      Settings.text({gettext_noop("{$label} — position"), label: "Blog"})    #=> "المدونة — الموضع"
  """
  @spec text(String.t() | {String.t(), keyword() | map()} | nil) :: String.t() | nil
  def text(nil), do: nil
  def text(msgid) when is_binary(msgid), do: Gettext.gettext(MishkaCmsCore.Gettext, msgid)

  def text({msgid, bindings}) when is_binary(msgid) do
    Gettext.gettext(
      MishkaCmsCore.Gettext,
      msgid,
      Map.new(bindings, fn {k, v} -> {k, text(v)} end)
    )
  end

  @doc "Registered definitions in a category (a settings-page tab)."
  @spec definitions(String.t()) :: [definition()]
  def definitions(category), do: Enum.filter(definitions(), &(&1.category == category))

  @doc "The registered definition for a key, or `nil`."
  @spec definition(String.t()) :: definition() | nil
  def definition(key), do: store() |> elem(0) |> Map.get(key)

  @doc "The distinct categories, in first-seen order (the settings-page tabs)."
  @spec categories() :: [String.t()]
  def categories, do: definitions() |> Enum.map(& &1.category) |> Enum.uniq()

  defp core_definitions do
    [
      define("site.title", :string,
        default: "MishkaCMS",
        category: "general",
        scope: :both,
        label: gettext_noop("Site title"),
        description: gettext_noop("Shown in the browser tab and anywhere the site names itself.")
      ),
      define("site.tagline", :string,
        default: "",
        trim: true,
        category: "general",
        scope: :both,
        label: gettext_noop("Tagline"),
        description:
          gettext_noop(
            "A short line about the site. SEO tags read it as \\{\\{site.tagline\\}\\}, in the page's language when Translations has it."
          )
      ),
      # Read for every time a page shows, see `MishkaCmsCore.Runtime.TimeZones`.
      define("site.time_zone", :string,
        default: MishkaCmsCore.Runtime.TimeZones.default(),
        trim: true,
        options: &MishkaCmsCore.Runtime.TimeZones.options/0,
        validate: &MishkaCmsCore.Runtime.TimeZones.cast/1,
        category: "general",
        scope: :both,
        label: gettext_noop("Time zone of this site"),
        global_label: gettext_noop("Time zone of a site that sets none"),
        description:
          gettext_noop(
            "Schedules, daily budgets and \"today\" on this site follow it. Times on its pages are shown in it."
          )
      ),
      define("site.logo", :image,
        default: "",
        category: "general",
        scope: :both,
        label: gettext_noop("Site logo"),
        description:
          gettext_noop(
            "From Media, or an address. Share images draw it on a white tile, so a logo made for a light background works, square or wide."
          )
      ),
      define("site.favicon", :image,
        default: "",
        category: "general",
        group: gettext_noop("App & home screen"),
        collapsed: true,
        scope: :both,
        label: gettext_noop("Favicon"),
        description:
          gettext_noop(
            "The small picture a browser tab and a search result show for the site's pages: a square PNG or SVG, from Media or an address."
          )
      ),
      define("site.app_icon", :image,
        default: "",
        category: "general",
        group: gettext_noop("App & home screen"),
        collapsed: true,
        scope: :both,
        label: gettext_noop("App icon"),
        description:
          gettext_noop(
            "A square image, at least 512×512 (PNG or SVG), for the home-screen icon on phones and the install manifest. Without it the favicon is used."
          )
      ),
      define("site.app_short_name", :string,
        default: "",
        trim: true,
        validate: &MishkaCmsCore.Runtime.SiteIcon.short_name?/1,
        category: "general",
        group: gettext_noop("App & home screen"),
        collapsed: true,
        scope: :site,
        label: gettext_noop("Short name"),
        description:
          gettext_noop(
            "The name under the icon on a phone's home screen. Keep it to about 12 characters. Empty: the site's name is used."
          )
      ),
      define("site.theme_color", :string,
        default: "",
        trim: true,
        validate: &MishkaCmsCore.Runtime.SiteIcon.color_or_empty?/1,
        category: "general",
        group: gettext_noop("App & home screen"),
        collapsed: true,
        scope: :site,
        label: gettext_noop("Theme color"),
        description:
          gettext_noop(
            "The color of the browser's toolbar on phones and of the installed app's title bar, as #rrggbb. Empty: none."
          )
      ),
      define("site.background_color", :string,
        default: "",
        trim: true,
        validate: &MishkaCmsCore.Runtime.SiteIcon.color_or_empty?/1,
        category: "general",
        group: gettext_noop("App & home screen"),
        collapsed: true,
        scope: :site,
        label: gettext_noop("Background color"),
        description:
          gettext_noop(
            "The color shown behind the icon while the installed app opens, as #rrggbb. Empty: none."
          )
      ),
      define("site.languages", :list,
        default: MishkaCmsCore.Runtime.Languages.default(),
        validate: &MishkaCmsCore.Runtime.Languages.cast/1,
        category: "general",
        scope: :both,
        label: gettext_noop("Languages"),
        description:
          gettext_noop(
            "The languages this site publishes in, as codes separated by commas — en, de, es. A page path's :lang segment answers only these. Only languages the master allows can be saved, and the ones the master requires are always included."
          )
      ),
      # Read on every request — see `MishkaCmsCore.Runtime.Languages.url_mode/1`.
      define("site.language_urls", :select,
        default: "prefix_others",
        category: "general",
        scope: :both,
        options: [
          {gettext_noop("The first language has no prefix — /blog, /de/blog"), "prefix_others"},
          {gettext_noop("Every language has a prefix — /en/blog, /de/blog"), "prefix_all"}
        ],
        label: gettext_noop("Language in addresses"),
        description:
          gettext_noop(
            "How an address names its language. With no prefix for the first language, an address that names none is answered in it, and one that names it is sent to the address without it. With a prefix for every language, an address that names none is sent to the visitor's language. Pages keep their paths either way."
          )
      ),
      define("site.allowed_languages", :list,
        default: [],
        validate: &MishkaCmsCore.Runtime.Languages.cast_master/1,
        category: "general",
        scope: :master,
        label: gettext_noop("Languages sites may publish"),
        description:
          gettext_noop(
            "Codes separated by commas. Leave empty to let every site publish any language; otherwise a site can only list these, and one it lists outside them is not published."
          )
      ),
      define("site.required_languages", :list,
        default: [],
        validate: &MishkaCmsCore.Runtime.Languages.cast_master/1,
        category: "general",
        scope: :master,
        label: gettext_noop("Languages every site publishes"),
        description:
          gettext_noop(
            "Codes separated by commas. Every site publishes these, whether it lists them or not. Leave empty to require none."
          )
      ),
      define("cms.offline", :boolean,
        default: false,
        category: "general",
        scope: :both,
        resolve: :any,
        label: gettext_noop("Take this site offline (maintenance mode)"),
        global_label: gettext_noop("Take every site offline (maintenance mode)"),
        description:
          gettext_noop(
            "Show a holding page to visitors while you make changes. Set on Global it covers every site and no site can turn itself back on; set on a site it covers that site alone. Signing in stays open so an admin can still get in; registering does not."
          )
      ),
      define("cms.maintenance_message", :text,
        default: gettext_noop("We are currently undergoing maintenance. Please check back soon."),
        category: "general",
        scope: :both,
        label: gettext_noop("Maintenance message"),
        description:
          gettext_noop(
            "The text visitors read on the built-in holding page while the site is offline. A site whose Error Page has an Offline entry shows that page instead."
          )
      ),
      # Read on every component render, through `MishkaCmsCore.Runtime.RenderMetrics.on?/0`.
      define("runtime.render_metrics", :boolean,
        default: false,
        category: "general",
        group: gettext_noop("Performance"),
        scope: :master,
        label: gettext_noop("Measure component render times"),
        description:
          gettext_noop(
            "Times every component a visitor's page draws, for the Performance Metrics card of each component. It adds about a microsecond to each component render, more for long lists inside nested components, so leave it off unless you are looking for a slow component."
          )
      ),
      # Read by every tracked operation, through `MishkaCmsCore.Agent.Receipts.on?/0`.
      define("agent.receipts", :boolean,
        default: false,
        category: "general",
        group: gettext_noop("Agents"),
        scope: :master,
        label: gettext_noop("Keep agent receipts"),
        description:
          gettext_noop(
            "Keeps a short-lived record of what each tracked operation actually did, checked stage by stage, for AI agents and admins to read. It adds one or two database reads to each tracked operation, so leave it off unless something reads the receipts."
          )
      ),
      define("notify.cms_core.user.permissions_changed", :boolean,
        default: true,
        category: "notifications",
        group: gettext_noop("Events"),
        scope: :both,
        label: gettext_noop("Notify admins when a user's permissions change"),
        description: gettext_noop("Sends an email to all administrators on any grant or revoke.")
      ),
      # Per-user opt-out (Settings → Preferences) — key mirrors `Notify.user_setting_key/1`.
      define("notify.pref.cms_core.user.permissions_changed", :boolean,
        default: true,
        category: "preferences",
        group: gettext_noop("Notifications"),
        scope: :user,
        label: gettext_noop("User permission changes"),
        description:
          gettext_noop("Tell me when an administrator grants or revokes someone's permissions.")
      ),
      define("notify.retention_read_days", :integer,
        default: 30,
        category: "notifications",
        group: gettext_noop("Retention"),
        scope: :global,
        label: gettext_noop("Delete read notifications after (days)"),
        description:
          gettext_noop("A notification someone has already read is pruned this many days later.")
      ),
      define("notify.retention_max_days", :integer,
        default: 180,
        category: "notifications",
        group: gettext_noop("Retention"),
        scope: :global,
        label: gettext_noop("Delete all notifications after (days)"),
        description: gettext_noop("Every notification is pruned at this age, read or not.")
      ),
      define("security.frame_origins", :list,
        default: [],
        validate: &MishkaCmsWeb.Runtime.Plugs.SecurityHeaders.frame_origins?/1,
        category: "security",
        group: gettext_noop("Embeds"),
        scope: :both,
        label: gettext_noop("Sites pages may embed"),
        description:
          gettext_noop(
            "Players a page may show in a frame — a video, a map — as https origins separated by commas. https://www.youtube-nocookie.com plays YouTube without cookies. Leave empty to allow none."
          )
      ),
      # The most tries `MishkaCmsCore.Accounts.AuthRateLimit` lets through in each window, read on
      # every try. The defaults are the numbers `MishkaCmsCore.Accounts.User` writes in its actions.
      define("security.sign_in_per_account", :integer,
        default: 10,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Sign-in attempts per account (per 15 minutes)"),
        description:
          gettext_noop(
            "How many times one account may try its password, right or wrong, before it waits for the 15 minutes to pass. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.sign_in_per_ip", :integer,
        default: 30,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Sign-in attempts per IP address (per 5 minutes)"),
        description:
          gettext_noop(
            "How many sign-ins one address may try, whatever accounts it names, before it waits for the 5 minutes to pass. Each site counts its own visitors; masters are counted together."
          )
      ),
      define("security.reset_request_per_account", :integer,
        default: 3,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Password reset requests per account (per hour)"),
        description:
          gettext_noop(
            "How many reset emails one account may be sent in an hour. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.reset_request_per_ip", :integer,
        default: 10,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Password reset requests per IP address (per hour)"),
        description:
          gettext_noop(
            "How many password resets one address may ask for in an hour, whatever the accounts. Each site counts its own visitors; masters are counted together."
          )
      ),
      define("security.magic_link_per_account", :integer,
        default: 3,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Sign-in link requests per account (per hour)"),
        description:
          gettext_noop(
            "How many sign-in link emails one account may be sent in an hour. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.magic_link_per_ip", :integer,
        default: 10,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Sign-in link requests per IP address (per hour)"),
        description:
          gettext_noop(
            "How many sign-in links one address may ask for in an hour, whatever the accounts. Each site counts its own visitors; masters are counted together."
          )
      ),
      # The seconds `MishkaCmsCore.Accounts.AuthRateLimit` holds an address to one mail of each
      # kind. The default is the window `MishkaCmsCore.Accounts.User` writes in its actions.
      define("security.reset_request_cooldown", :integer,
        default: 60,
        min: 0,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Seconds between password reset emails to one account"),
        description:
          gettext_noop(
            "Once reset instructions are sent, how long the same email waits before another may be sent. 0 lets the next one through at once. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.magic_link_cooldown", :integer,
        default: 60,
        min: 0,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Seconds between sign-in link emails to one account"),
        description:
          gettext_noop(
            "Once a sign-in link is sent, how long the same email waits before another may be sent; the Resend button counts it down. 0 lets the next one through at once. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.register_per_ip", :integer,
        default: 10,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("New accounts per IP address (per hour)"),
        description:
          gettext_noop(
            "How many accounts one address may register in an hour. Each site counts its own visitors; masters are counted together."
          )
      ),
      define("security.change_password_per_account", :integer,
        default: 10,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Password change attempts per account (per 15 minutes)"),
        description:
          gettext_noop(
            "How many times one signed-in account may try its current password to change it, right or wrong, before it waits for the 15 minutes to pass. Each site counts its own accounts; masters are counted together."
          )
      ),
      define("security.totp_per_account", :integer,
        default: 5,
        min: 1,
        category: "security",
        group: gettext_noop("Sign-in limits"),
        scope: :master,
        label: gettext_noop("Wrong authenticator codes per account (per 5 minutes)"),
        description:
          gettext_noop(
            "How many wrong codes from an authenticator app one account may try — signing in, setting one up or turning it off — before it waits for the 5 minutes to pass. A right one starts the count again. Each site counts its own accounts; masters are counted together."
          )
      ),
      # TWO-STEP SIGN-IN FOR ADMINS — see `MishkaCmsCore.Accounts.SecondFactor.policy/1`. The global
      # one wins unless it leaves the choice to each site.
      define("security.two_step.every_site", :select,
        default: "sites",
        category: "security",
        group: gettext_noop("Two-step sign-in"),
        scope: :master,
        options: [
          {gettext_noop("Each site decides"), "sites"},
          {gettext_noop("Off"), "off"},
          {gettext_noop("Optional"), "optional"},
          {gettext_noop("Recommended"), "recommended"},
          {gettext_noop("Required"), "required"}
        ],
        label: gettext_noop("Two-step sign-in for admins on every site"),
        description:
          gettext_noop(
            "Each site decides: every site's own choice applies, and the master site's to masters. Off: nobody is asked for a code, even with an authenticator set up. Optional: each admin chooses. Recommended: admins without one are reminded at each sign-in and on the dashboard. Required: an admin without one sets one up before using the dashboard."
          )
      ),
      define("security.two_step", :select,
        default: "optional",
        category: "security",
        group: gettext_noop("Two-step sign-in"),
        scope: :site,
        written_by: :master_on_master_site,
        options: [
          {gettext_noop("Off"), "off"},
          {gettext_noop("Optional"), "optional"},
          {gettext_noop("Recommended"), "recommended"},
          {gettext_noop("Required"), "required"}
        ],
        label: gettext_noop("Two-step sign-in for this site's admins"),
        description:
          gettext_noop(
            "Off: nobody is asked for a code, even with an authenticator set up. Optional: each admin chooses. Recommended: admins without one are reminded at each sign-in and on the dashboard. Required: an admin without one sets one up before using the dashboard. A master's choice for every site comes first."
          )
      ),
      # Read at each picture upload — see `MishkaCmsCore.Runtime.Media.privacy/1`.
      define("media.privacy", :select,
        default: "remove_sensitive",
        category: "media",
        scope: :site,
        options: [
          {gettext_noop("Remove location, serial numbers and hidden data"), "remove_sensitive"},
          {gettext_noop("Remove all metadata"), "strip_all"},
          {gettext_noop("Keep everything"), "keep"}
        ],
        label: gettext_noop("Metadata in uploaded pictures"),
        description:
          gettext_noop(
            "A photo can carry where it was taken, the serial numbers of the camera and a small copy of the picture before it was cropped, and anyone who downloads it can read them. Remove location, serial numbers and hidden data takes those out and keeps the rest, such as the copyright. Remove all metadata takes everything out. Keep everything stores the file as it came. A picture is only re-saved when there is something to take out."
          )
      ),
      # Read on every request for /robots.txt — see `MishkaCmsCoreWeb.SeoController`.
      define("seo.robots.extra", :text,
        default: "",
        category: "seo",
        scope: :both,
        label: gettext_noop("Extra robots.txt rules"),
        description:
          gettext_noop(
            "Lines added to robots.txt below the rules every site has, which keep crawlers out of /admin/, /api/, the sign-in pages and /_preview/. Disallow: / hides the whole site; an Allow: line opens a path again."
          )
      ),
      # Read when the site's sitemap is built, and a change rebuilds it — see
      # `MishkaCmsCore.Runtime.Compilers.SitemapCompiler`.
      define("seo.sitemap.paths", :list,
        default: [],
        validate: &sitemap_paths?/1,
        category: "seo",
        scope: :site,
        label: gettext_noop("Extra sitemap addresses"),
        description:
          gettext_noop(
            "Addresses on this site the sitemap lists besides its pages, separated by commas — /pricing, /contact. Each starts with / and is one address, with no : or *, written as a URL spells it — a space is %20."
          )
      )
    ] ++
      MishkaCmsCore.Runtime.Media.Provider.settings() ++
      email_definitions() ++
      sign_in_definitions() ++
      MishkaCmsCore.Captcha.settings() ++ MishkaCmsCore.Runtime.ShareCardQueue.settings()
  end

  # THE SIGN-IN METHODS FIRST, each provider's keys straight under their table, then what the gate
  # closes and who still gets in: a provider switched on shows its keys where it was switched.
  defp sign_in_definitions do
    methods = MishkaCmsCore.Accounts.SignInProvider.methods_group()

    {table, gate} =
      Enum.split_with(MishkaCmsCore.Accounts.AuthGate.definitions(), &(&1.group == methods))

    table ++ MishkaCmsCore.Accounts.SignInProvider.settings() ++ gate
  end

  defp mail_address(""), do: {:ok, ""}
  defp mail_address(value), do: MishkaCmsCore.Mail.address(value)

  # THE EMAIL TAB. Which provider a site sends through and that provider's own fields come from
  # `MishkaCmsCore.Mail.settings/0` — the registered provider plugins — and the sender is the
  # site's own, like the provider: a site never sends as another one. The masters' email goes with
  # the master site's, so there a master alone writes them, under whatever key a provider keeps
  # below `mailer.`, one whose plugin is stopped included.
  defp email_definitions do
    [provider | provider_fields] = MishkaCmsCore.Mail.settings()

    [
      define("mailer.", :string, match: :prefix, written_by: :master_on_master_site),
      provider,
      define("mailer.from", :string,
        default: "",
        validate: &mail_address/1,
        category: "email",
        group: gettext_noop("Sender"),
        scope: :site,
        resolve: :own,
        written_by: :master_on_master_site,
        label: gettext_noop("Outgoing email \"from\" address"),
        description:
          gettext_noop(
            "Every email this site sends comes from this address, on a domain its provider has verified. Empty sends from noreply@ the site's own domain."
          ),
        attention_on_default: true
      ),
      define("mailer.from_name", :string,
        default: "",
        category: "email",
        group: gettext_noop("Sender"),
        scope: :site,
        resolve: :own,
        written_by: :master_on_master_site,
        label: gettext_noop("Sender name"),
        description:
          gettext_noop("The name shown beside the address. Empty means the site's title.")
      ),
      define("mailer.reply_to", :string,
        default: "",
        validate: &mail_address/1,
        category: "email",
        group: gettext_noop("Sender"),
        scope: :site,
        resolve: :own,
        written_by: :master_on_master_site,
        label: gettext_noop("Reply-to address"),
        description:
          gettext_noop("Where a reply goes when it should not go to the from address. Optional.")
      )
    ] ++
      provider_fields ++
      [
        define("mailer.history_days", :integer,
          default: 30,
          min: 1,
          max: 365,
          category: "email",
          group: gettext_noop("History"),
          scope: :master,
          label: gettext_noop("Keep the email history for (days)"),
          description:
            gettext_noop("A site's older entries are deleted when it next sends an email.")
        ),
        define("mailer.linked_history_days", :integer,
          default: 365,
          min: 1,
          max: 3650,
          category: "email",
          group: gettext_noop("History"),
          scope: :master,
          label: gettext_noop("Keep an email about an order or account for (days)"),
          description:
            gettext_noop(
              "An email about a record, such as an order's receipt, is part of its history, so it is kept longer."
            )
        )
      ]
  end

  # One address on the site each, as a URL spells it: `/pricing`, `/search?q=a&b=c`, never a pattern
  # that stands for many.
  defp sitemap_paths?(paths),
    do: Enum.all?(paths, &Regex.match?(~r{\A/[A-Za-z0-9\-._~!$&'()+,;=/?%@]*\z}, &1))

  defp provider_definitions do
    Application.get_env(:mishka_cms_core, :settings_providers, [])
    |> Enum.filter(&Code.ensure_loaded?/1)
    |> Enum.flat_map(& &1.definitions())
  end

  defp plugin_definitions do
    case MishkaInstaller.Event.Hook.call("settings:register", %{definitions: []}) do
      %{definitions: definitions} when is_list(definitions) -> definitions
      _ -> []
    end
  end

  # Every missing global default in one upsert, and with it each one stored under an older
  # declaration, written as `put/3` writes one: the cache holds each row before its broadcast goes
  # out. A row at a time was a write, a read and a call for each of some seventy defaults on a fresh
  # database.
  defp seed_defaults(definitions, loaded) do
    existing = all_global()
    global = Enum.filter(definitions, &(&1.scope in [:global, :both, :master]))
    {stored, missing} = Enum.split_with(global, &Map.has_key?(existing, &1.key))

    stored
    |> Enum.reject(&loaded_as?(&1, loaded[&1.key]))
    |> Enum.filter(&other_default?(&1, existing[&1.key]))
    |> untouched()
    |> Enum.concat(missing)
    |> Enum.map(fn definition ->
      params(
        definition.key,
        definition.default,
        [
          category: definition.category,
          source: definition.source,
          description: definition.description,
          editable?: definition.editable?
        ],
        :omit
      )
    end)
    |> seed()
  end

  defp loaded_as?(%{default: default}, %{default: default}), do: true
  defp loaded_as?(_definition, _loaded), do: false

  # As the row holds it: a declared atom or date is a string there.
  defp other_default?(%{type: :secret}, _stored), do: false

  defp other_default?(%{default: default}, stored),
    do: as_stored(default) != as_stored(stored)

  defp as_stored(value), do: value |> JSON.encode!() |> JSON.decode!()

  # Which of the values that are not the declared default are an older default, not somebody's own.
  # One read at a start, none where every value is the declared one, and none again on a later load
  # of the same declarations, which the settings page does each time it opens.
  defp untouched([]), do: []

  defp untouched(definitions) do
    keys =
      Setting
      |> Ash.Query.for_read(:untouched_defaults, %{keys: Enum.map(definitions, & &1.key)})
      |> Ash.Query.select([:key])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.key)

    Enum.filter(definitions, &(&1.key in keys))
  end

  defp seed([]), do: :ok

  defp seed(inputs) do
    %Ash.BulkResult{records: records, notifications: notifications, errors: errors} =
      Ash.bulk_create(inputs, Setting, :master_seed,
        authorize?: false,
        return_records?: true,
        return_notifications?: true,
        return_errors?: true
      )

    if errors not in [nil, []],
      do: Logger.error("[Settings] declared defaults were not stored: #{inspect(errors)}")

    Enum.each(records || [], &SettingsState.put(&1.site_id, &1.key, &1.value))
    Ash.Notifier.notify(notifications || [])
    :ok
  end

  defp store, do: :persistent_term.get(@definitions_key, {%{}, [], []})
end
