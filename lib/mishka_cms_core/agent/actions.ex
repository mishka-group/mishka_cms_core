# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.Actions do
  @moduledoc """
  The Ash actions an agent may call, derived from an extension's own resources, and the
  `mishka_installer` plugin an extension declares them with.

  An extension supervises one plugin on the `"agent:actions"` event. It names its Ash domains, the
  actions no agent should reach (each with the reason why) and the rules a reader of the event
  should apply. Every other action of every resource of those domains becomes one plain map:

      defmodule MyExtension.Plugins.AgentActions do
        use MishkaCmsCore.Agent.Actions,
          domains: [MyExtension],
          group: "content",
          skip: [
            {MyExtension.ViewCount, :all, "counted by the page view, not by a person"},
            {MyExtension.Article, [:engine_read], "read only by the worker"}
          ],
          rules: [{MyExtension.Article, :permanent_destroy, :person}]
      end

      MishkaCmsCore.Agent.Actions.all()
      #=> [
      #     %{
      #       name: "my_extension:article:publish",
      #       resource: MyExtension.Article,
      #       action: :publish,
      #       master_action: :master_publish,
      #       type: :update,
      #       group: "content",
      #       open_to: :staff,
      #       rule: nil,
      #       rule_when: nil,
      #       rule_on: nil,
      #       alone: false,
      #       summary: "Publishes an article",
      #       app: :my_extension
      #     },
      #     ...
      #   ]

  The core declares nothing here and acts on nothing it carries: a reader of the event, such as
  the CMS hub, turns the maps into tools and runs them as the person they act for. Only plain data
  crosses the event, so an extension depends on the core and never on a reader.

  ## Options of `use`

    * `domains` — required, the Ash domains whose resources are derived.
    * `skip` — `{resource, :all | [action], reason}`: the actions of `resource` no agent reaches,
      with a written reason. A pair of twins is one tool, so naming either twin skips both.
    * `rules` — `{resource, action, :ask | :person | :never}`, carried on the map as `rule`. A
      rule may hold only for some calls, by two lists beside it (see "What a call sets, and what
      the record is"): `when`, the values the call sets, and `on`, the values the record it changes
      has now. `{resource, action, :alone}` says that a change runs alone though nothing takes it
      back, such as the words of a draft only its writer sees; it is carried as `alone`.
    * `reads` — `{resource, [action]}`: the generic actions of `resource` that only read and write
      nothing, such as one answering a page's settings or a record's state. Their map's `type` is
      `:read`, so a reader treats them as a read. Naming either twin marks the pair.
    * `changes` — `{resource, [action]}`: the generic actions of `resource` that make a plain
      change a person makes again in the admin at any time, such as marking their own
      notifications read. Their map's `type` is `:update`, so a reader treats them as a change it
      may run alone, never as a permanent one. Naming either twin marks the pair.
    * `staff` — `{resource, [action]}`: actions of a resource with no tenant that a site user runs
      too, as the admin lets them, such as a log read whose rows the read itself keeps to the
      reader's site. Their map's `open_to` is `:staff`; the resource's own policies still decide
      every call. Naming either twin marks the pair.
    * `prefix` — the first part of every name; by default each domain's short name.
    * `group` — the group every map belongs to; by default the prefix.
    * `priority` — the plugin's place on the event, `50` by default.

  A declaration that is not whole fails the extension's build: an unknown option, a domain that is
  not an Ash domain, a skip with no reason, a skip or a rule that names a resource outside the
  domains or an action the resource does not have, a rule on a skipped action, a rule other than
  the four, a `when` naming an input the action does not take, an `on` naming no public attribute
  of the resource, a value that attribute cannot have, or an action that changes no record, a read
  or a change that is not a generic action or is skipped, or a `staff` action that is skipped or
  of a resource with a tenant.

  A domain may be compiled in the same project as its plugin: the plugin's build waits for it.

  ## What a call sets, and what the record is

  A change is worth a person's yes for one of two reasons: the call makes something so (it
  publishes), or the record it changes is so already (visitors read it). The two seldom have the same
  values, so a rule names each on its own:

      rules: [
        # Setting any of the three asks; of the comments there are, only an approved one's words do.
        {MyExtension.Comment, :update,
         {:ask, when: [status: ["approved", "flagged", "spam"]], on: [status: ["approved"]]}},
        # Nothing the call sets asks, only the article it is about: a published one.
        {MyExtension.Article, :add_tag, {:ask, on: [status: ["published", "scheduled"]]}}
      ]

    * `when` — each name is an argument of the action or an attribute it accepts. A `create` that
      leaves it out sets its default.
    * `on` — each name is a public attribute of the resource, whose values are the ones that mean
      "visitors see this record". Only for an `update` or a `destroy`, which have a record.

  Each list holds at least one value, and one that matches is enough. A rule with `when` and no `on`
  holds for the record too, by the same values: the rule of a package that names no `on` yet.

  ## The map

    * `name` — `"<prefix>:<resource>:<action>"`. The prefix is the domain's short name with no
      `mishka_` (`runtime`, `accounts`, `blog`), the segment before it for a domain named `Domain`
      (`MishkaCmsCore.Activity.Domain` is `activity`), the resource its module after the domain's
      (`MishkaBlog.BlogPost` is `blog_post`, `MishkaCmsCore.Runtime.Page.Version` is
      `page_version`), and the action its name without `master_`. It is the stem
      `MishkaCmsCore.Agent.Operation` and `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`
      use, so a hand-written operation and its derived map meet by name.
    * `resource`, `type`, `app` — the Ash resource, the action's type (`:read` for a generic action
      declared in `reads`, `:update` for one declared in `changes`), and the resource's OTP app.
    * `action` — what a site user runs, `nil` when only a master may.
    * `master_action` — the `master_x` twin of `x` a master runs; `nil` when there is none, and a
      master then runs `action`.
    * `open_to` — `:staff` for an action of a resource with a tenant or one declared in `staff`,
      `:master` for one that only exists as `master_x` or whose resource has no tenant. The resource's own policies decide the
      rest, as they do in the admin.
    * `rule` — the declared rule, or `nil`.
    * `rule_when` — `nil` when the rule holds for every call, otherwise the input it holds for, as
      a map of each input's name to the values that bring the rule in:
      `%{status: ["published", "scheduled"]}`. A call setting any one of them is ruled, and so is
      one that changes a record which has it now, or makes one that gets it by default; the core
      carries this as data, and a reader of the event applies it.
    * `rule_on` — the values the record has now that bring the rule in, as `rule_when` has them:
      `%{status: ["published"]}`; `nil` when the rule names none.
    * `alone` — whether the change is declared to run alone, though nothing takes it back.
    * `summary` — the action's `description` (its master twin's when it has none). An action with
      neither gets a sentence from its type and resource. A site user's action that reads its
      master twin's sentence is told what a master does across every site, so it is given one of
      its own; `MishkaCmsCore.Test.AgentActionsCase` lists both kinds so they get written. A site
      user's summary says what it does for whoever may run it, so it never speaks of a master.

  ## Read with no process and no query

  A plugin's maps are derived from `Ash.Resource.Info` on the first read and kept in
  `:persistent_term` under `{MishkaCmsCore.Agent.Actions, plugin}`. A later read asks the event,
  whose plugins run in the caller, and each answers from that term: no process call and no query.
  Stopping the plugin in the installer takes its maps off the event at once. `forget/1` drops the
  kept maps, for a node whose resources were recompiled while it ran.

  ## Telemetry

    * `[:mishka_cms, :agent_actions, :derived]` — a plugin's maps were derived on a first read.
      Measurements: `count` (maps), `duration` (native time units). Metadata: `plugin`.
  """
  use GuardedStruct

  alias MishkaInstaller.Event.Hook

  @event "agent:actions"
  @rules [:ask, :person, :never]
  @options [:domains, :prefix, :group, skip: [], rules: [], reads: [], changes: [], staff: []]

  @shapes %{
    skip: "each skip is {resource, :all | [action], reason} with a written reason",
    rules:
      "each rule is {resource, action, :ask | :person | :never}, {resource, action, {rule, when: [input: [value, ...]], on: [attribute: [value, ...]]}} with one of the two or both, or {resource, action, :alone}",
    reads: "each read is {resource, [action]}",
    changes: "each change is {resource, [action]}",
    staff: "each staff entry is {resource, [action]}"
  }

  @verbs %{
    read: "Reads",
    create: "Creates",
    update: "Changes",
    destroy: "Removes",
    action: "Runs an action on"
  }

  @type rule() :: :ask | :person | :never

  @type action() :: %{
          name: String.t(),
          resource: module(),
          action: atom() | nil,
          master_action: atom() | nil,
          type: :read | :create | :update | :destroy | :action,
          group: String.t(),
          open_to: :staff | :master,
          rule: rule() | nil,
          rule_when: %{optional(atom()) => [term(), ...]} | nil,
          rule_on: %{optional(atom()) => [term(), ...]} | nil,
          alone: boolean(),
          summary: String.t(),
          app: atom() | nil
        }

  @type report() :: %{
          declared: [String.t()],
          skipped: [{module(), atom(), String.t()}],
          uncovered: [{module(), atom()}],
          unknown: [{String.t(), atom()}],
          twice: [String.t()],
          undescribed: [String.t()],
          borrowed: [String.t()],
          for_masters: [String.t()]
        }

  guardedstruct do
    field(:domains, list(), enforce: true, derives: "validate(list, not_empty)")
    field(:prefix, String.t(), derives: "sanitize(trim) validate(string, not_empty)")
    field(:group, String.t(), derives: "sanitize(trim) validate(string, not_empty)")

    field(:skip, list(),
      default: [],
      validator: {MishkaCmsCore.Agent.Actions, :checked},
      derives: "validate(list)"
    )

    field(:rules, list(),
      default: [],
      validator: {MishkaCmsCore.Agent.Actions, :checked},
      derives: "validate(list)"
    )

    field(:reads, list(),
      default: [],
      validator: {MishkaCmsCore.Agent.Actions, :checked},
      derives: "validate(list)"
    )

    field(:changes, list(),
      default: [],
      validator: {MishkaCmsCore.Agent.Actions, :checked},
      derives: "validate(list)"
    )

    field(:staff, list(),
      default: [],
      validator: {MishkaCmsCore.Agent.Actions, :checked},
      derives: "validate(list)"
    )
  end

  @doc "The declaration the plugin was built with, see `declare!/1`."
  @callback declaration() :: t()

  @doc false
  defmacro __using__(opts) do
    {priority, declared} = Keyword.pop(opts, :priority, 50)

    quote do
      use MishkaInstaller.Event.Hook,
        event: unquote(@event),
        initial: %{priority: unquote(priority)}

      @behaviour MishkaCmsCore.Agent.Actions

      @agent_actions MishkaCmsCore.Agent.Actions.declare!(unquote(declared))

      @impl MishkaCmsCore.Agent.Actions
      def declaration, do: @agent_actions

      @impl true
      def call(%{actions: actions} = state) when is_list(actions),
        do:
          {:reply, %{state | actions: actions ++ MishkaCmsCore.Agent.Actions.actions(__MODULE__)}}

      def call(state), do: {:reply, state}
    end
  end

  @doc "The event an actions plugin listens on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Builds a declaration from the options of `use`, raising `ArgumentError` when it is not whole
  (see "Options of `use`"). `use` calls it while the plugin compiles, so a broken declaration fails
  the extension's build.

      MishkaCmsCore.Agent.Actions.declare!(
        domains: [MyExtension],
        skip: [{MyExtension.ViewCount, :all, "counted by the page view, not by a person"}]
      )
      #=> %MishkaCmsCore.Agent.Actions{domains: [MyExtension], skip: [...], rules: [], ...}

      MishkaCmsCore.Agent.Actions.declare!(domains: [MyExtension], skip: [{MyExtension.ViewCount, :all}])
      ** (ArgumentError) invalid agent actions declaration: ...a written reason...
  """
  @spec declare!(keyword()) :: t()
  def declare!(opts) do
    opts
    |> Keyword.validate!(@options)
    |> Map.new()
    |> builder()
    |> built!()
    |> known!()
  end

  defp built!({:ok, declaration}), do: declaration

  defp built!({:error, errors}),
    do: raise(ArgumentError, "invalid agent actions declaration: #{inspect(errors)}")

  defp known!(declaration) do
    resources = Enum.flat_map(declaration.domains, &resources!/1)

    Enum.each(declaration.skip, fn {resource, actions, _reason} ->
      resource!(resource, resources, "skips")
      actions!(resource, actions, "skips")
    end)

    Enum.each(declaration.rules, fn {resource, action, rule} ->
      resource!(resource, resources, "has a rule on")
      actions!(resource, [action], "has a rule on")
      unskipped!(declaration, resource, action)
      inputs!(resource, action, rule)
      on_record!(resource, action, rule)
    end)

    Enum.each(declaration.reads, fn {resource, actions} ->
      resource!(resource, resources, "reads")
      actions!(resource, actions, "reads")
      Enum.each(actions, &generic!(declaration, resource, &1, "reads", "a read"))
    end)

    Enum.each(declaration.changes, fn {resource, actions} ->
      resource!(resource, resources, "changes")
      actions!(resource, actions, "changes")
      Enum.each(actions, &generic!(declaration, resource, &1, "changes", "a change"))
    end)

    Enum.each(declaration.staff, fn {resource, actions} ->
      resource!(resource, resources, "opens to staff")
      actions!(resource, actions, "opens to staff")
      untenanted!(resource)
      Enum.each(actions, &staffed!(declaration, resource, &1))
    end)

    declaration
  end

  defp untenanted!(resource) do
    case Ash.Resource.Info.multitenancy_strategy(resource) do
      nil ->
        :ok

      _strategy ->
        declared!("it opens #{inspect(resource)} to staff, whose tenant opens it already")
    end
  end

  defp staffed!(declaration, resource, action) do
    case reason(declaration, resource, action) do
      nil ->
        :ok

      _reason ->
        declared!("it opens #{inspect(resource)} #{inspect(action)} to staff, which it skips")
    end
  end

  defp generic!(declaration, resource, action, verb, kind) do
    case {Ash.Resource.Info.action(resource, action), reason(declaration, resource, action)} do
      {%{type: :action}, nil} ->
        :ok

      {%{type: :action}, _reason} ->
        declared!("it #{verb} #{inspect(resource)} #{inspect(action)}, which it skips")

      {%{type: type}, _reason} ->
        declared!(
          "it #{verb} #{inspect(resource)} #{inspect(action)}, a #{type} action: only a generic one is declared #{kind}"
        )
    end
  end

  # A HARD WAIT, so a domain compiled in the same project as the plugin is waited for. The soft
  # `Code.ensure_compiled/1` is the first wait the compiler gives up on when every file waits on
  # another, and the domain then read as no module at all.
  defp resources!(domain) when is_atom(domain) do
    domain
    |> Code.ensure_compiled!()
    |> domain!()
  end

  defp resources!(domain), do: declared!("#{inspect(domain)} is not a module")

  defp domain!(domain) do
    case Spark.Dsl.is?(domain, Ash.Domain) do
      true -> Ash.Domain.Info.resources(domain)
      false -> declared!("#{inspect(domain)} is not an Ash domain")
    end
  end

  defp resource!(resource, resources, doing) do
    case resource in resources do
      true -> :ok
      false -> declared!("it #{doing} #{inspect(resource)}, not a resource of its domains")
    end
  end

  defp actions!(_resource, :all, _doing), do: :ok

  defp actions!(resource, actions, doing) do
    case Enum.reject(actions, &Ash.Resource.Info.action(resource, &1)) do
      [] ->
        :ok

      missing ->
        declared!("it #{doing} #{inspect(resource)} #{inspect(missing)}, not its actions")
    end
  end

  defp unskipped!(declaration, resource, action) do
    case reason(declaration, resource, action) do
      nil ->
        :ok

      _reason ->
        declared!("it has a rule on #{inspect(resource)} #{inspect(action)}, which it skips")
    end
  end

  defp inputs!(resource, action, {_rule, conditions}) do
    acting = Ash.Resource.Info.action(resource, action)
    taken = Enum.map(acting.arguments, & &1.name) ++ List.wrap(Map.get(acting, :accept))

    case Keyword.keys(conditions[:when] || []) -- taken do
      [] ->
        :ok

      missing ->
        declared!(
          "its rule on #{inspect(resource)} #{inspect(action)} asks of #{inspect(missing)}, not an input the action takes"
        )
    end
  end

  defp inputs!(_resource, _action, _rule), do: :ok

  defp on_record!(resource, action, {_rule, [_ | _] = conditions}) do
    case {conditions[:on], Ash.Resource.Info.action(resource, action)} do
      {nil, _action} ->
        :ok

      {values, %{type: type}} when type in [:update, :destroy] ->
        Enum.each(values, &attribute!(resource, action, &1))

      {_values, _changes_no_record} ->
        declared!(
          "its rule on #{inspect(resource)} #{inspect(action)} asks what the record is, and only an update or a destroy changes one"
        )
    end
  end

  defp on_record!(_resource, _action, _rule), do: :ok

  defp attribute!(resource, action, {name, values}) do
    case Ash.Resource.Info.public_attribute(resource, name) do
      nil ->
        declared!(
          "its rule on #{inspect(resource)} #{inspect(action)} asks of #{inspect(name)}, not a public attribute of the record"
        )

      %{type: type, constraints: constraints} ->
        case Enum.reject(values, &value?(type, &1, constraints)) do
          [] ->
            :ok

          other ->
            declared!(
              "its rule on #{inspect(resource)} #{inspect(action)} asks of #{inspect(name)} for #{inspect(other)}, which it never is"
            )
        end
    end
  end

  defp value?(type, value, constraints) do
    with {:ok, cast} when not is_nil(cast) <- Ash.Type.cast_input(type, value, constraints),
         {:ok, _fits} <- Ash.Type.apply_constraints(type, cast, constraints) do
      true
    else
      _no_value -> false
    end
  end

  defp declared!(reason), do: raise(ArgumentError, "invalid agent actions declaration: #{reason}")

  @doc false
  def checked(field, items) when is_map_key(@shapes, field) and is_list(items) do
    items
    |> Enum.reject(&fits?(field, &1))
    |> fitted(field, items)
  end

  def checked(field, value), do: {:ok, field, value}

  defp fits?(:skip, {resource, actions, reason})
       when is_atom(resource) and is_binary(reason) and (actions == :all or is_list(actions)),
       do: String.trim(reason) != "" and (actions == :all or names?(actions))

  defp fits?(:rules, {resource, action, {rule, [_ | _] = conditions}})
       when is_atom(resource) and is_atom(action),
       do:
         rule in @rules and Keyword.keyword?(conditions) and
           Enum.sort(Keyword.keys(conditions)) in [[:when], [:on], [:on, :when]] and
           Enum.all?(conditions, fn {_list, values} -> conditions?(values) end)

  defp fits?(:rules, {resource, action, rule}) when is_atom(resource) and is_atom(action),
    do: rule in [:alone | @rules]

  defp fits?(field, {resource, actions})
       when field in [:reads, :changes, :staff] and is_atom(resource),
       do: names?(actions)

  defp fits?(_field, _item), do: false

  defp conditions?([_ | _] = conditions), do: Enum.all?(conditions, &condition?/1)
  defp conditions?(_none), do: false

  defp condition?({input, [_ | _] = values}) when is_atom(input),
    do: Enum.all?(values, &(is_binary(&1) or is_atom(&1) or is_number(&1)))

  defp condition?(_condition), do: false

  defp names?([_ | _] = actions), do: Enum.all?(actions, &is_atom/1)
  defp names?(_actions), do: false

  defp fitted([], field, items), do: {:ok, field, items}

  defp fitted(unfit, field, _items),
    do: {:error, field, "#{@shapes[field]}; these are not: #{inspect(unfit)}"}

  @doc """
  Every derived map of every running plugin, the first of each name. None when the event's
  plugins cannot run, or none is installed.

      MishkaCmsCore.Agent.Actions.all()
      #=> [%{name: "blog:blog_post:publish", action: :publish, master_action: :master_publish, ...}, ...]
  """
  @spec all() :: [action()]
  def all do
    @event
    |> Hook.call(%{actions: []}, cannot_run: :cannot_run)
    |> served()
  end

  defp served(%{actions: actions}) when is_list(actions), do: Enum.uniq_by(actions, & &1.name)
  defp served(_none), do: []

  @doc """
  The running plugins' map named `name`, or `nil`.

      MishkaCmsCore.Agent.Actions.lookup("blog:blog_post:publish")
      #=> %{name: "blog:blog_post:publish", resource: MishkaBlog.BlogPost, ...}
  """
  @spec lookup(String.t()) :: action() | nil
  def lookup(name) when is_binary(name), do: Enum.find(all(), &(&1.name == name))

  @doc """
  The maps of one plugin, derived on the first call and kept in `:persistent_term` after it.
  Answers whether or not the plugin runs; `all/0` answers only for running ones.
  """
  @spec actions(module()) :: [action()]
  def actions(plugin) do
    {__MODULE__, plugin}
    |> :persistent_term.get(nil)
    |> kept(plugin)
  end

  defp kept(nil, plugin) do
    {duration, actions} = :timer.tc(fn -> derive(plugin.declaration()) end, :native)

    :persistent_term.put({__MODULE__, plugin}, actions)

    :telemetry.execute(
      [:mishka_cms, :agent_actions, :derived],
      %{count: length(actions), duration: duration},
      %{plugin: plugin}
    )

    actions
  end

  defp kept(actions, _plugin), do: actions

  @doc "Drops the maps kept for `plugin`, so the next read derives them again."
  @spec forget(module()) :: :ok
  def forget(plugin) do
    :persistent_term.erase({__MODULE__, plugin})
    :ok
  end

  @doc """
  Derives the maps of a declaration from its domains' resources, each time it is called. Readers
  use `all/0` or `actions/1`, which keep the answer.

      [domains: [MyExtension]]
      |> MishkaCmsCore.Agent.Actions.declare!()
      |> MishkaCmsCore.Agent.Actions.derive()
      #=> [%{name: "my_extension:article:read", action: :read, master_action: :master_read, ...}, ...]
  """
  @spec derive(t()) :: [action()]
  def derive(%__MODULE__{} = declaration) do
    rules =
      Map.new(declaration.rules, fn {resource, action, rule} -> {{resource, action}, rule} end)

    for domain <- declaration.domains,
        resource <- Ash.Domain.Info.resources(domain),
        {stem, action, master} <- pairs(resource),
        reason(declaration, resource, name(action || master)) == nil,
        do: shape(declaration, domain, resource, stem, action, master, rules)
  end

  defp reason(declaration, resource, name) do
    twins = twins(name)

    Enum.find_value(declaration.skip, fn {skipped, actions, reason} ->
      skipped == resource and
        (actions == :all or Enum.any?(actions, &(Atom.to_string(&1) in twins))) and
        reason
    end)
  end

  defp twins(name) do
    case Atom.to_string(name) do
      "master_" <> stem = master -> [master, stem]
      stem -> [stem, "master_" <> stem]
    end
  end

  defp pairs(resource) do
    actions = Ash.Resource.Info.actions(resource)
    names = MapSet.new(actions, &Atom.to_string(&1.name))
    masters = Map.new(actions, &{Atom.to_string(&1.name), &1})

    Enum.flat_map(actions, &pair(&1, names, masters))
  end

  defp pair(%{name: name} = action, names, masters) do
    case Atom.to_string(name) do
      "master_" <> stem -> alone(MapSet.member?(names, stem), stem, action)
      stem -> [{stem, action, Map.get(masters, "master_" <> stem)}]
    end
  end

  defp alone(true, _stem, _master), do: []
  defp alone(false, stem, master), do: [{stem, nil, master}]

  defp shape(declaration, domain, resource, stem, action, master, rules) do
    prefix = declaration.prefix || short(domain)
    acting = action || master
    ruled = Map.get(rules, {resource, name(action)}) || Map.get(rules, {resource, name(master)})

    %{
      name: Enum.join([prefix, segment(resource, domain), stem], ":"),
      resource: resource,
      action: name(action),
      master_action: name(master),
      type: typed(declaration, resource, [action, master], acting.type),
      group: declaration.group || prefix,
      open_to:
        open_to(
          action,
          Ash.Resource.Info.multitenancy_strategy(resource),
          listed?(declaration.staff, resource, [action, master])
        ),
      rule: rule(ruled, :rule),
      rule_when: rule(ruled, :when),
      rule_on: rule(ruled, :on),
      alone: ruled == :alone,
      summary: summary(described(action) || described(master), acting.type, resource),
      app: Application.get_application(resource)
    }
  end

  defp typed(declaration, resource, twins, type) do
    cond do
      listed?(declaration.reads, resource, twins) -> :read
      listed?(declaration.changes, resource, twins) -> :update
      true -> type
    end
  end

  defp listed?(entries, resource, twins) do
    names = for %{name: name} <- twins, do: name

    Enum.any?(entries, fn {listed, actions} ->
      listed == resource and Enum.any?(actions, &(&1 in names))
    end)
  end

  defp rule(none, _part) when none in [nil, :alone], do: nil
  defp rule({rule, _conditions}, :rule), do: rule
  defp rule({_rule, conditions}, list), do: conditions[list] && Map.new(conditions[list])
  defp rule(rule, :rule), do: rule
  defp rule(_rule, _list), do: nil

  defp name(nil), do: nil
  defp name(%{name: name}), do: name

  defp open_to(nil, _strategy, _staff?), do: :master
  defp open_to(_action, nil, true), do: :staff
  defp open_to(_action, nil, false), do: :master
  defp open_to(_action, _strategy, _staff?), do: :staff

  defp described(%{description: description}) when is_binary(description) do
    case String.trim(description) do
      "" -> nil
      summary -> summary
    end
  end

  defp described(_action), do: nil

  defp summary(nil, type, resource),
    do: "#{@verbs[type]} #{resource |> Module.split() |> List.last() |> humanized()} records."

  defp summary(described, _type, _resource), do: described

  defp humanized(segment), do: segment |> Macro.underscore() |> String.replace("_", " ")

  defp short(domain) do
    domain
    |> Module.split()
    |> named()
    |> Macro.underscore()
    |> String.replace_prefix("mishka_", "")
  end

  defp named([_ | _] = segments) do
    case Enum.reverse(segments) do
      ["Domain", name | _rest] -> name
      [name | _rest] -> name
    end
  end

  defp segment(resource, domain) do
    resource
    |> Module.split()
    |> own(Module.split(domain))
    |> Enum.map_join("_", &Macro.underscore/1)
  end

  defp own([same | [_ | _] = rest], [same | others]), do: own(rest, others)
  defp own(segments, _domain), do: segments

  @doc """
  What a plugin declares and what it leaves out, read again from its resources: the names it
  serves, every skipped action with its reason, and what is wrong.

    * `uncovered` — an action of a resource of the domains that no served map runs and no skip
      names, such as one added after the maps were kept.
    * `unknown` — a served map's action or master twin that its resource does not have.
    * `twice` — a name served by more than one map.
    * `undescribed` — a served map whose summary was written for it, because neither twin has a
      `description`.
    * `borrowed` — a served map whose site user's action has no `description` of its own, so its
      summary is its master twin's, which says what a master does across every site.
    * `for_masters` — a served map a site user may run (`open_to: :staff`) whose own summary speaks
      of a master ("for master users", "of every site for a master"), which a site user is not.

  `MishkaCmsCore.Test.AgentActionsCase` asserts on it; a coverage page can print it.

      MishkaCmsCore.Agent.Actions.report(MyExtension.Plugins.AgentActions)
      #=> %{declared: ["my_extension:article:read", ...],
      #     skipped: [{MyExtension.ViewCount, :read, "counted by the page view, not by a person"}, ...],
      #     uncovered: [], unknown: [], twice: [], undescribed: [], borrowed: [], for_masters: []}
  """
  @spec report(module()) :: report()
  def report(plugin) do
    declaration = plugin.declaration()
    served = actions(plugin)

    reached =
      served
      |> Enum.flat_map(&[{&1.resource, &1.action}, {&1.resource, &1.master_action}])
      |> MapSet.new()

    present =
      for domain <- declaration.domains,
          resource <- Ash.Domain.Info.resources(domain),
          %{name: name} <- Ash.Resource.Info.actions(resource),
          do: {resource, name, reason(declaration, resource, name)}

    %{
      declared: Enum.map(served, & &1.name),
      skipped: Enum.filter(present, &elem(&1, 2)),
      uncovered:
        for(
          {resource, name, nil} <- present,
          not MapSet.member?(reached, {resource, name}),
          do: {resource, name}
        ),
      unknown:
        for(
          map <- served,
          twin <- [map.action, map.master_action],
          twin != nil and Ash.Resource.Info.action(map.resource, twin) == nil,
          do: {map.name, twin}
        ),
      twice: for({name, count} <- Enum.frequencies_by(served, & &1.name), count > 1, do: name),
      undescribed: for(map <- served, undescribed?(map), do: map.name),
      borrowed: for(map <- served, borrowed?(map), do: map.name),
      for_masters: for(map <- served, for_masters?(map), do: map.name)
    }
  end

  defp for_masters?(%{open_to: :staff} = map),
    do: not borrowed?(map) and Regex.match?(~r/\bmasters?\b/iu, map.summary)

  defp for_masters?(_map), do: false

  defp borrowed?(%{action: nil}), do: false
  defp borrowed?(%{master_action: nil}), do: false

  defp borrowed?(map),
    do:
      map.resource |> Ash.Resource.Info.action(map.action) |> described() == nil and
        not undescribed?(map)

  defp undescribed?(map) do
    [map.action, map.master_action]
    |> Enum.reject(&is_nil/1)
    |> Enum.all?(&(map.resource |> Ash.Resource.Info.action(&1) |> described() == nil))
  end
end
