# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Actions.SiteSettings do
  @moduledoc """
  The body of `MishkaCmsCore.Runtime.SiteSetting`'s actions, and the rules the settings page draws
  its fields by, so the page and the actions read a setting the same way: `reach/3` (editable,
  read-only or hidden in a scope) and `current/3` (the value a scope holds now).

  ## Answers

    * `:read` — `%{site_id: site_id | nil, settings: [setting]}`, each setting
      `%{key, label, category, type, scope, editable, value, stored}`. `value` is `nil` and `stored`
      one of `:set`, `:unset` or `:unreadable` for a secret; `stored` is `nil` for any other.
    * `:put`, `:reset` — `%{site_id: site_id | nil, saved: [key], unchanged: [key]}`.
    * `:clear_secret` — `%{site_id: site_id | nil, key: key}`.
    * `:send_test_email` — `%{to: address, message_id: id | nil}`.
    * `:test_captcha` — `%{passed: boolean, message: text}`.
    * `:redraw_share_cards` — `%{sites: [site_id]}`, the sites a redraw is queued for.
    * `:languages` — `%{site_id, languages: [%{code, name, direction}], url_mode, allowed,
      required}`, `languages` as the site publishes them (`MishkaCmsCore.Runtime.Languages.site/1`).
    * `:put_languages` — as `:put` answers, over `site.languages` and `site.language_urls`.
    * `:widget_settings` — `[%{widget, title, settings: [%{key, type, label, value, default,
      options, min, max}]}]`, one per widget the actor may see that declares a setting.
    * `:put_widget_settings` — `%{widget, saved: [key]}`.

  ## Refusals

  A refused save is an `Ash.Error.Invalid` holding one `Ash.Error.Changes.InvalidArgument` per
  key, on the `:values` field with the key as its path; a value its setting's `:validate` refused
  with a sentence (`MishkaCmsCore.Settings.cast/2`) carries that sentence as its message; a save that would shut the actor out is one
  with no path, carrying `locks_out/0`. A test email the provider refused is one on `:to` with the
  provider's words.

  ## A site's own values

  On a site, `:reset` takes the site's own value of each key away, so the site reads the global
  value again (or the default, for a setting with no global one) instead of keeping the default
  as a value of its own; in Global it writes the defaults. A `:put` of a blank for a setting the
  site overrides and whose type holds no blank, an `:integer` or a `:select` of a `:both`
  setting, does the same for that key (`inherits_blank?/3`). Either is answered among `saved`
  when the site held a value, among `unchanged` when it held none. A setting declared
  `reset: false` (the bucket a site's files are read from) is refused by `:reset` and changed
  only on its own.

  ## Secrets and agents

  An agent never writes a secret: a `:put` an agent sends (its input's context holds
  `shared.hub`, as the CMS hub's door sets it) refuses every key whose definition is `:secret`,
  saying a person sets it in the admin, and so does its `:clear_secret`. A person's save from the
  settings page writes them as before, and no answer ever holds a secret's value.

  ## What the masters' sign-in reads

  Masters sign in with the master site's sign-in providers, captcha and two-step rule, and their
  emails go out with its email settings, so there a master alone changes these
  (`MishkaCmsCore.Settings.master_writes?/2`): a site admin's `:put`, `:reset` and `:clear_secret`
  of one are refused, saying a master sets it, and so is their `:send_test_email`. Global has no
  email settings, so a test email names a site.

  ## Settings an extension owns

  Some settings change only through their extension's own flow, such as a switch that first
  checks what it switches to. Before a `:put`, `:reset` or `:put_languages` writes anything, and
  after every core check has passed, the `"settings:save:check"` mishka_installer event
  (`save_check_event/0`) is handed the keys about to change:

      %{
        step: :put | :reset,
        site_id: site_id | nil,
        actor: actor,
        agent: boolean,
        writes: %{key => value},
        refused: %{},
        routed: %{}
      }

  `writes` holds only the keys that change, each with the value the scope reads once saved; a key
  left as it was is not asked about. `agent` is true for a call the CMS hub sends. A plugin answers
  for the keys it owns and leaves the rest alone:

    * `refused: %{key => sentence}` refuses the whole save, naming that key with that sentence,
      and nothing is written;
    * `routed: %{key => (-> :ok | {:ok, term} | {:error, sentence | Ash error})}` takes the key's
      write over: once the whole save is checked, the core runs that function in place of its own
      write, and the key is answered among `saved`. A function's error stops the save there, with
      what was written before it kept, as a failed write of the core's own does. A route that is
      not a function of no argument refuses the save.

  The core names no extension here. While the event's plugins cannot run, every key of the save
  is refused, as what they would refuse cannot be told.

      defmodule MyExtension.Plugins.ModeSetting do
        use MishkaInstaller.Event.Hook, event: "settings:save:check", initial: %{priority: 50}

        @impl true
        def call(%{writes: %{"my_extension.mode" => mode}} = state) do
          switch = fn -> MyExtension.Mode.switch(state.site_id, mode, state.actor) end
          {:reply, put_in(state, [:routed, "my_extension.mode"], switch)}
        end

        def call(state), do: {:reply, state}
      end

  ## Telemetry

    * `[:mishka_cms, :settings, :saved]` — a save or a reset wrote. Measurements: `count` (keys
      written). Metadata: `site_id`, `keys`, `step` (`:put`, `:reset` or `:clear_secret`). Never a
      value.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias MishkaCmsCore.Accounts.{AdminSite, AuthGate}
  alias MishkaCmsCore.Dashboard.Widget
  alias MishkaCmsCore.Runtime.{Languages, ShareCard}
  alias MishkaCmsCore.{Captcha, Mail, Settings}
  alias MishkaInstaller.Event.Hook

  @most 200

  @unknown dgettext_noop("errors", "is not a setting")
  @not_yours dgettext_noop("errors", "is not yours to change")
  @read_only dgettext_noop("errors", "cannot be changed here")
  @master_only dgettext_noop("errors", "is set by a master")
  @pick_site dgettext_noop("errors", "goes out with a site's settings: pick the site first")
  @kept dgettext_noop("errors", "is kept by Reset: change it on its own")
  @unset :__mishka_setting_unset__
  @refused dgettext_noop("errors", "is not a value this setting takes")
  @not_secret dgettext_noop("errors", "is not a secret")
  @secret dgettext_noop("errors", "is a secret, cleared with clear_secret")
  @person_only dgettext_noop(
                 "errors",
                 "is a secret an agent never sets: ask a person to set it in the admin"
               )
  @too_many dgettext_noop("errors", "holds more settings than one save takes")
  @no_widget dgettext_noop("errors", "is not a dashboard widget you can see")
  @not_declared dgettext_noop(
                  "errors",
                  "is not a setting of this widget, or not a value it takes"
                )
  @save_check "settings:save:check"
  @loading dgettext_noop(
             "errors",
             "cannot be saved until the extension that owns it has loaded: try again in a moment"
           )
  @owned dgettext_noop("errors", "changes only through the extension that owns it")
  @language_keys %{languages: "site.languages", url_mode: "site.language_urls"}
  @locks_out dgettext_noop(
               "errors",
               "would shut you out too: add your permission or email to Still allowed first"
             )

  @doc "The message a save refused for shutting its actor out carries."
  @spec locks_out() :: String.t()
  def locks_out, do: @locks_out

  @impl true
  def run(input, opts, context) do
    site_id = scope(input.arguments, context.tenant)
    step(Keyword.fetch!(opts, :step), input, site_id, context.actor)
  end

  defp scope(_arguments, tenant) when is_binary(tenant), do: tenant
  defp scope(arguments, _no_tenant), do: Map.get(arguments, :site_id)

  @doc """
  Whether `definition` is `:editable`, `:readonly` or `:hidden` to `actor` where `site_id` is in
  view (`nil` for Global): a `:master` setting lives in Global alone, a `:site` one on a site alone,
  a `:global` one is read on a site and written in Global, one declared `editable?: false` is
  read-only everywhere, and one a master alone writes on `site_id`
  (`MishkaCmsCore.Settings.master_writes?/2`) is read-only to anybody else.
  """
  @spec reach(Settings.definition(), String.t() | nil, map() | nil) ::
          :editable | :readonly | :hidden
  def reach(definition, site_id, actor) do
    case {scoped(definition.scope, site_id), editable?(definition, site_id, actor)} do
      {:editable, false} -> :readonly
      {reach, _editable} -> reach
    end
  end

  defp editable?(%{editable?: false}, _site_id, _actor), do: false

  defp editable?(definition, site_id, actor),
    do: AdminSite.master?(actor) or not Settings.master_writes?(definition, site_id)

  defp scoped(:master, nil), do: :editable
  defp scoped(:master, _site_id), do: :hidden
  defp scoped(:site, nil), do: :hidden
  defp scoped(:global, site_id) when is_binary(site_id), do: :readonly
  defp scoped(_scope, _site_id), do: :editable

  @doc """
  What `definition` is set to where `site_id` is in view, as the settings page shows it: a site's
  own value for a setting it resolves on its own, the actor's own preference for a `:user` one, and
  `""` for a secret, which is never read back.
  """
  @spec current(Settings.definition(), String.t() | nil, map() | nil) :: term()
  def current(%{type: :secret}, _site_id, _actor), do: ""

  def current(%{resolve: resolve} = definition, site_id, _actor)
      when resolve in [:own, :any] and is_binary(site_id),
      do: Settings.get_own(definition.key, definition.default, site_id)

  def current(%{scope: :user} = definition, _site_id, %{id: user_id}),
    do: Settings.get_user(definition.key, user_id, definition.default)

  def current(definition, site_id, _actor),
    do: Settings.get(definition.key, definition.default, site_id)

  defp step(:read, %{arguments: arguments}, site_id, actor) do
    settings =
      arguments
      |> Map.get(:category)
      |> definitions()
      |> Enum.filter(&Settings.writable?(&1, actor))
      |> Enum.flat_map(&shown(&1, site_id, actor))

    answered = %{site_id: site_id, settings: settings}
    {:ok, answered}
  end

  defp step(:put, %{arguments: %{values: values}}, _site_id, _actor)
       when map_size(values) > @most,
       do: {:error, refusal(:values, nil, @too_many)}

  defp step(:put, %{arguments: %{values: values}, context: context}, site_id, actor) do
    values
    |> Enum.map(fn {key, raw} ->
      context |> agent?() |> put(to_string(key), raw, site_id, actor)
    end)
    |> saved(context, site_id, actor, :put)
  end

  defp step(:languages, _input, site_id, _actor) do
    answered = %{
      site_id: site_id,
      languages: site_id |> Languages.site() |> Enum.map(&language/1),
      url_mode: Languages.url_mode(site_id),
      allowed: Languages.allowed(),
      required: Languages.required()
    }

    {:ok, answered}
  end

  defp step(:put_languages, %{arguments: arguments, context: context}, site_id, actor) do
    plan =
      for {name, key} <- @language_keys,
          raw = Map.get(arguments, name),
          raw != nil,
          do: planned(key, language_value(raw), site_id, actor, :cast)

    saved(plan, context, site_id, actor, :put)
  end

  defp step(:widget_settings, _input, _site_id, actor) do
    layout = Widget.layout(actor)

    answered =
      for widget <- Widget.collect(actor),
          settings = Widget.settings(widget),
          settings != [] do
        values = Widget.config(widget, actor, layout)

        %{
          widget: widget.id,
          title: Settings.text(widget.title),
          settings: Enum.map(settings, &widget_setting(&1, values))
        }
      end

    {:ok, answered}
  end

  defp step(:put_widget_settings, %{arguments: %{values: values}}, _site_id, _actor)
       when map_size(values) > @most,
       do: {:error, refusal(:values, nil, @too_many)}

  defp step(:put_widget_settings, %{arguments: %{widget: id, values: values}}, _site_id, actor) do
    with {:ok, widget} <- seen_widget(id, actor),
         {:ok, saved} <- widget_saved(actor, widget, values) do
      answered = %{widget: id, saved: saved}
      {:ok, answered}
    end
  end

  defp step(:reset, %{arguments: %{keys: keys}, context: context}, site_id, actor) do
    keys
    |> Enum.uniq()
    |> Enum.map(&planned(&1, :default, site_id, actor, :default))
    |> saved(context, site_id, actor, :reset)
  end

  defp step(:clear_secret, %{arguments: %{key: key}, context: context}, site_id, actor) do
    with :ok <- person(agent?(context), key),
         {:ok, definition} <- secret(key, site_id, actor),
         {:ok, _cleared} <- write(definition, "", site_id, actor) do
      written(:clear_secret, site_id, [key])

      answered = %{site_id: site_id, key: key}
      {:ok, answered}
    end
  end

  defp step(:send_test_email, %{arguments: %{to: to}} = input, site_id, actor) do
    with :ok <- may(input, "mailer.provider", actor),
         :ok <- on_a_site(site_id, to),
         :ok <- sends_here(input, site_id, actor) do
      case Mail.send_test(site_id, to, actor: actor) do
        {:ok, message_id} ->
          answered = %{to: to, message_id: message_id}
          {:ok, answered}

        {:error, why} ->
          {:error, InvalidArgument.exception(field: :to, value: to, message: why)}
      end
    end
  end

  defp step(:redraw_share_cards, %{arguments: arguments} = input, site_id, actor) do
    with :ok <- may(input, "site.logo", actor),
         {:ok, sites} <-
           ShareCard.redraw_all(site_id, force: true, producer: Map.get(arguments, :producer)) do
      answered = %{sites: sites}
      {:ok, answered}
    end
  end

  defp step(:test_captcha, %{arguments: arguments} = input, site_id, actor) do
    with :ok <- may(input, "security.captcha.provider", actor) do
      {passed, message} =
        case Captcha.test(site_id, Map.get(arguments, :token), %{remote_ip: nil}) do
          {:ok, text} -> {true, text}
          {:error, text} -> {false, text}
        end

      answered = %{passed: passed, message: message}
      {:ok, answered}
    end
  end

  defp definitions(nil), do: Settings.definitions()
  defp definitions(category), do: Settings.definitions(category)

  defp shown(definition, site_id, actor) do
    case reach(definition, site_id, actor) do
      :hidden -> []
      reach -> [entry(definition, reach, site_id, actor)]
    end
  end

  defp entry(%{type: :secret} = definition, reach, site_id, _actor),
    do:
      definition
      |> described(reach)
      |> Map.merge(%{value: nil, stored: stored(Settings.secret_hint(definition.key, site_id))})

  defp entry(definition, reach, site_id, actor),
    do:
      definition
      |> described(reach)
      |> Map.merge(%{value: current(definition, site_id, actor), stored: nil})

  defp described(definition, reach),
    do: %{
      key: definition.key,
      label: Settings.text(definition.label),
      category: definition.category,
      type: definition.type,
      scope: definition.scope,
      editable: reach == :editable
    }

  defp stored(nil), do: :unset
  defp stored(:unreadable), do: :unreadable
  defp stored(_last_four), do: :set

  defp language(code),
    do: %{code: code, name: Languages.name(code), direction: Languages.direction(code)}

  defp language_value(url_mode) when is_atom(url_mode), do: Atom.to_string(url_mode)
  defp language_value(languages), do: languages

  defp widget_setting(setting, values),
    do: %{
      key: setting.key,
      type: setting.type,
      label: Settings.text(Map.get(setting, :label, setting.key)),
      value: Map.get(values, setting.key),
      default: Map.get(setting, :default),
      options: for({_label, value} <- Map.get(setting, :options, []), do: value),
      min: Map.get(setting, :min),
      max: Map.get(setting, :max)
    }

  defp seen_widget(id, actor) do
    case Enum.find(Widget.collect(actor), &(&1.id == id)) do
      nil -> {:error, refusal(:widget, id, @no_widget)}
      widget -> {:ok, widget}
    end
  end

  defp widget_saved(actor, widget, values) do
    named = Map.new(values, fn {key, raw} -> {to_string(key), raw} end)

    case Widget.put_config(actor, widget, named) do
      {:ok, saved} ->
        {:ok, saved}

      {:error, keys} ->
        errors = Enum.map(keys, &refusal(:values, &1, @not_declared))
        {:error, Ash.Error.Invalid.exception(errors: errors)}
    end
  end

  defp agent?(%{shared: %{hub: _hub}}), do: true
  defp agent?(_context), do: false

  defp put(true, key, raw, site_id, actor) do
    case Settings.definition(key) do
      %{type: :secret} -> {:refused, key, @person_only}
      _definition -> planned(key, raw, site_id, actor, :cast)
    end
  end

  defp put(false, key, raw, site_id, actor), do: planned(key, raw, site_id, actor, :cast)

  defp person(true, key), do: {:error, refusal(:key, key, @person_only)}
  defp person(false, _key), do: :ok

  defp planned(key, raw, site_id, actor, how) do
    with {:ok, definition} <- defined(key),
         :ok <- writable(definition, actor),
         :ok <- editable(definition, site_id, actor),
         :ok <- resettable(definition, how) do
      definition
      |> valued(raw, how, site_id)
      |> planned_as(definition, site_id, actor)
    else
      {:error, message} -> {:refused, key, message}
    end
  end

  # A SITE'S OWN VALUE TAKEN AWAY reads the global one again, or the default: planned only when the
  # site holds one, so a reset of a site that set nothing writes nothing.
  defp planned_as(:inherit, definition, site_id, _actor) do
    case Settings.get_own(definition.key, @unset, site_id) do
      @unset -> {:unchanged, definition.key}
      _own -> {:inherit, definition, fallback(definition)}
    end
  end

  defp planned_as({:ok, value}, definition, site_id, actor),
    do: unchanged(definition, value, site_id, actor)

  defp planned_as({:error, message}, definition, _site_id, _actor),
    do: {:refused, definition.key, message}

  defp resettable(%{reset: false}, :default), do: {:error, @kept}
  defp resettable(_definition, _how), do: :ok

  # What the site reads once its own value is gone: the global value of a setting it overrides,
  # else the default.
  defp fallback(%{scope: :both} = definition) do
    case Map.get(definition, :resolve, :override) do
      :own -> definition.default
      _from_global -> Settings.get(definition.key, definition.default)
    end
  end

  defp fallback(definition), do: definition.default

  defp defined(key) do
    case Settings.definition(key) do
      nil -> {:error, @unknown}
      definition -> {:ok, definition}
    end
  end

  defp writable(definition, actor) do
    case Settings.writable?(definition, actor) do
      true -> :ok
      false -> {:error, @not_yours}
    end
  end

  defp editable(definition, site_id, actor) do
    case {reach(definition, site_id, actor), Settings.master_writes?(definition, site_id)} do
      {:editable, _master_writes} -> :ok
      {:readonly, true} -> {:error, @master_only}
      _not_here -> {:error, @read_only}
    end
  end

  defp valued(%{type: :secret}, :default, :default, _site_id), do: {:error, @secret}

  defp valued(%{scope: scope}, :default, :default, site_id)
       when scope in [:both, :site] and is_binary(site_id),
       do: :inherit

  defp valued(definition, :default, :default, _site_id), do: {:ok, definition.default}

  defp valued(definition, raw, :cast, site_id) do
    case inherits_blank?(definition, raw, site_id) do
      true -> :inherit
      false -> cast(definition, raw)
    end
  end

  @doc """
  Whether `raw` asks a site to use the global value of `definition` again: a blank, on a site
  (`site_id`), for a `:both` setting the site overrides (`resolve: :override`) whose type holds no
  blank of its own, an `:integer` or a `:select`. A blank `:string` or `:list` stays a value of the
  site's own, as an empty tagline is.
  """
  @spec inherits_blank?(Settings.definition(), term(), String.t() | nil) :: boolean()
  def inherits_blank?(%{scope: :both, type: type} = definition, raw, site_id)
      when type in [:integer, :select] and is_binary(site_id),
      do: Map.get(definition, :resolve, :override) == :override and blank?(raw)

  def inherits_blank?(_definition, _raw, _site_id), do: false

  defp blank?(nil), do: true
  defp blank?(raw) when is_binary(raw), do: String.trim(raw) == ""
  defp blank?(_raw), do: false

  defp cast(definition, raw) do
    with true <- in_bounds?(definition, raw),
         {:ok, value} <- Settings.cast(definition, raw) do
      {:ok, value}
    else
      {:error, sentence} -> {:error, sentence}
      _refused -> {:error, @refused}
    end
  end

  @doc """
  Whether `raw` is inside the `min`/`max` its `:integer` definition declares, where
  `MishkaCmsCore.Settings.cast/2` would bound it without a word. Any other definition, or a value
  that does not parse, is in bounds here and refused by the cast.
  """
  @spec in_bounds?(Settings.definition(), term()) :: boolean()
  def in_bounds?(%{type: :integer} = definition, raw) do
    case Settings.cast(Map.drop(definition, [:min, :max]), raw) do
      {:ok, number} -> Settings.cast(definition, raw) == {:ok, number}
      _refused -> true
    end
  end

  def in_bounds?(_definition, _raw), do: true

  defp unchanged(definition, value, site_id, actor) do
    case current(definition, site_id, actor) == value do
      true -> {:unchanged, definition.key}
      false -> {:write, definition, value}
    end
  end

  defp saved(plan, context, site_id, actor, step) do
    with :ok <- refused(plan),
         {:ok, routes} <- owned(plan, context, site_id, actor, step),
         :ok <- locked_out(plan, site_id, actor),
         :ok <- write_all(plan, routes, site_id, actor) do
      keys =
        for {kind, definition, _value} <- plan, kind in [:write, :inherit], do: definition.key

      written(step, site_id, keys)

      answered = %{
        site_id: site_id,
        saved: keys,
        unchanged: for({:unchanged, key} <- plan, do: key)
      }

      {:ok, answered}
    end
  end

  defp refused(plan) do
    case for({:refused, key, message} <- plan, do: refusal(:values, key, message)) do
      [] -> :ok
      errors -> {:error, Ash.Error.Invalid.exception(errors: errors)}
    end
  end

  @doc "The event an extension refuses or takes over the save of the settings it owns on (see the moduledoc)."
  @spec save_check_event() :: String.t()
  def save_check_event, do: @save_check

  defp owned(plan, context, site_id, actor, step) do
    plan
    |> writes()
    |> asked_owners(%{step: step, site_id: site_id, actor: actor, agent: agent?(context)})
  end

  defp writes(plan),
    do:
      for(
        {kind, definition, value} <- plan,
        kind in [:write, :inherit],
        into: %{},
        do: {definition.key, value}
      )

  defp asked_owners(writes, _call) when map_size(writes) == 0, do: {:ok, %{}}

  defp asked_owners(writes, call) do
    asked = Map.merge(call, %{writes: writes, refused: %{}, routed: %{}})
    loading = %{asked | refused: Map.new(writes, fn {key, _value} -> {key, @loading} end)}

    @save_check
    |> Hook.call(asked, cannot_run: loading)
    |> owners_said(writes)
  end

  defp owners_said(%{refused: refused}, _writes) when is_map(refused) and map_size(refused) > 0,
    do:
      {:error,
       Ash.Error.Invalid.exception(
         errors: for({key, sentence} <- refused, do: refusal(:values, key, sentence))
       )}

  defp owners_said(%{routed: routed}, writes) when is_map(routed) do
    routes = for {key, route} <- routed, is_map_key(writes, key), into: %{}, do: {key, route}

    case for({key, route} <- routes, not is_function(route, 0), do: key) do
      [] ->
        {:ok, routes}

      keys ->
        {:error,
         Ash.Error.Invalid.exception(errors: Enum.map(keys, &refusal(:values, &1, @owned)))}
    end
  end

  defp owners_said(_not_an_answer, _writes), do: {:ok, %{}}

  defp locked_out(plan, site_id, actor) do
    pending =
      for {kind, definition, value} <- plan,
          kind in [:write, :inherit],
          into: %{},
          do: {{site_id, definition.key}, value}

    case map_size(pending) > 0 and AuthGate.locks_out?(site_id, actor, pending) do
      true -> {:error, refusal(:values, nil, @locks_out)}
      false -> :ok
    end
  end

  defp write_all(plan, routes, site_id, actor) do
    Enum.reduce_while(plan, :ok, fn
      {kind, %{key: key}, _value}, :ok
      when kind in [:write, :inherit] and is_map_key(routes, key) ->
        routes |> Map.fetch!(key) |> then(& &1.()) |> routed(key)

      {:write, definition, value}, :ok ->
        case write(definition, value, site_id, actor) do
          {:ok, _stored} -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end

      {:inherit, definition, _value}, :ok ->
        case Settings.delete_as(actor, definition.key, site_id) do
          {:ok, _removed} -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end

      _left, :ok ->
        {:cont, :ok}
    end)
  end

  defp routed(:ok, _key), do: {:cont, :ok}
  defp routed({:ok, _written}, _key), do: {:cont, :ok}

  defp routed({:error, sentence}, key) when is_binary(sentence),
    do: {:halt, {:error, refusal(:values, key, sentence)}}

  defp routed({:error, error}, _key), do: {:halt, {:error, error}}

  defp write(%{scope: :user} = definition, value, _site_id, %{id: user_id}),
    do: Settings.put_user(definition.key, value, user_id)

  defp write(definition, value, site_id, actor),
    do:
      Settings.put_as(actor, definition.key, value,
        site_id: site_id,
        category: definition.category,
        source: definition.source,
        editable?: definition.editable?
      )

  defp secret(key, site_id, actor) do
    with {:ok, definition} <- defined(key),
         :ok <- secret_type(definition),
         :ok <- writable(definition, actor),
         :ok <- editable(definition, site_id, actor) do
      {:ok, definition}
    else
      {:error, message} -> {:error, refusal(:key, key, message)}
    end
  end

  defp secret_type(%{type: :secret}), do: :ok
  defp secret_type(_definition), do: {:error, @not_secret}

  defp may(input, key, actor) do
    case Settings.definition(key) do
      %{} = definition when is_map(actor) ->
        if Settings.writable?(definition, actor), do: :ok, else: forbidden(input)

      _none ->
        forbidden(input)
    end
  end

  defp on_a_site(nil, to),
    do: {:error, InvalidArgument.exception(field: :to, value: to, message: @pick_site)}

  defp on_a_site(_site_id, _to), do: :ok

  defp sends_here(input, site_id, actor) do
    case AdminSite.master?(actor) or not Settings.master_writes?("mailer.provider", site_id) do
      true -> :ok
      false -> forbidden(input)
    end
  end

  defp forbidden(input),
    do:
      {:error,
       Ash.Error.Forbidden.Policy.exception(resource: input.resource, action: input.action.name)}

  defp refusal(field, nil, message), do: InvalidArgument.exception(field: field, message: message)

  defp refusal(field, key, message),
    do: InvalidArgument.exception(field: field, value: key, message: message, path: [key])

  defp written(_step, _site_id, []), do: :ok

  defp written(step, site_id, keys),
    do:
      :telemetry.execute([:mishka_cms, :settings, :saved], %{count: length(keys)}, %{
        site_id: site_id,
        keys: keys,
        step: step
      })
end
