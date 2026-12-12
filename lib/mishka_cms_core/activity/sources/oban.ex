# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.Sources.Oban do
  @moduledoc """
  Activity source backed by Oban job telemetry. Attaches once on app boot
  via `attach/0` (called from MishkaCmsCore.Application.start/2).

  ## How it works

    * Telemetry handler catches `:oban, :job, :start | :stop | :exception`
      events and rebroadcasts them on a set of PubSub topics so subscribers
      get exactly the slice they asked for (see "Topics").
    * Initial fetch reads recent rows from the `oban_jobs` table, filtered to
      the same scope.
    * A job reads as its worker in words: the words an installed union source gives it
      (`MishkaCmsCore.Activity.Behaviours.UnionSource` `job_label/1`), else the worker's own name
      (`worker_label/2`).
    * A job given up on (`state: :discard`) tells the sidebar's status row
      (`MishkaCmsCore.Layouts.SidebarStatus.changed/1`), so its failed-jobs
      line follows without a reload.
    * Job → entry mapping treats exceptions and discards as errors,
      retryables as warnings, everything else as info.

  ## Scope keys read

    * `:current_user` — tenants only see their `site_id`.
    * `:resources` — optional list of resource modules. When present, only
      jobs whose `args["resource"]` matches one of them are shown (e.g. the
      Component admin page passes `[MishkaCmsCore.Runtime.Component]`).

  ## Topics

  A job is rebroadcast on every topic that applies to it, so a subscriber
  picks the most specific one for its scope:

    * `oban_activity` — all jobs (master, no resource filter)
    * `oban_activity:site:<id>` — jobs for one site
    * `oban_activity:res:<Module>` — jobs for one resource (any site)
    * `oban_activity:site:<id>:res:<Module>` — one resource on one site

  ## Where `site_id` / `resource` come from

  `site_id` is read from either args shape:

    * top-level: `%{"site_id" => "<uuid>"}`
    * nested:    `%{"data" => %{"site_id" => "<uuid>"}}` — used by
      MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker.

  `resource` is read from `args["resource"]` (the inspected module string set
  by `MishkaCmsCore.Runtime.Resources.Changes.SendToOban`). Jobs without one
  never appear on a resource-scoped topic.

  ## Skipping a failed job

  An admin who does not want a failed job tried again skips it (`skip/3`), with an optional short
  reason, and can bring it back (`bring_back/2`); both go through `MishkaCmsCore.Skip` with the
  source `"core:job"`, so the job's notifications are cleaned and the sidebar's failed-jobs line,
  the bell and the open activity logs follow at once. A skipped job is an entry with the action and
  the severity `:skipped` and its `skip_reason`; it is not counted by `failed_count/2` nor listed
  as an error.

  See `MishkaCmsCore.Activity.Behaviours.Source` for the behaviour contract.
  """

  @behaviour MishkaCmsCore.Activity.Behaviours.Source

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ecto.Query

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Helpers
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Skip

  @topic "oban_activity"
  @skip_source "core:job"
  @skip_permission "admin:dashboard:runtime:activity"
  @skip_key "__skipped__"
  @core_owner "cms"
  @handler_id "mishka-cms-core-activity-oban"
  @job_parts ~w(AshOban Worker Workers Scheduler Schedulers)
  @job_words ~w(worker workers scheduler schedulers)

  @doc "Attach Oban telemetry → PubSub bridge. Idempotent."
  def attach do
    :telemetry.detach(@handler_id)

    :telemetry.attach_many(
      @handler_id,
      [
        [:oban, :job, :start],
        [:oban, :job, :stop],
        [:oban, :job, :exception]
      ],
      &__MODULE__.handle_telemetry/4,
      nil
    )
  end

  @doc false
  def handle_telemetry([:oban, :job, event], _measurements, %{job: job} = meta, _config) do
    payload = %{__oban__: true, job: job, event: event}
    site_id = job_site_id(job)
    resource = job_resource(job)

    broadcast(@topic, payload)
    if meta[:state] == :discard, do: MishkaCmsCore.Layouts.SidebarStatus.changed(site_id)
    if site_id, do: broadcast(site_topic(site_id), payload)
    if resource, do: broadcast(res_topic(resource), payload)
    if site_id && resource, do: broadcast(site_res_topic(site_id, resource), payload)

    :ok
  end

  def handle_telemetry(_, _, _, _), do: :ok

  defp broadcast(topic, payload) do
    MishkaCmsCore.PubSub
    |> Phoenix.PubSub.broadcast(
      topic,
      %Phoenix.Socket.Broadcast{topic: topic, event: "oban_activity", payload: payload}
    )
  end

  @impl true
  def topics(scope) do
    case {Helpers.reach(scope[:current_user]), scope_resources(scope)} do
      {:nothing, _mods} -> []
      {:everything, nil} -> [@topic]
      {{:site, id}, nil} -> [site_topic(id)]
      {:everything, mods} -> Enum.map(mods, &res_topic/1)
      {{:site, id}, mods} -> Enum.map(mods, &site_res_topic(id, &1))
    end
  end

  defp site_topic(id), do: "#{@topic}:site:#{id}"
  defp res_topic(module), do: "#{@topic}:res:#{module}"
  defp site_res_topic(id, module), do: "#{@topic}:site:#{id}:res:#{module}"

  @impl true
  def handles?(%Phoenix.Socket.Broadcast{payload: %{__oban__: true}}), do: true
  def handles?(_), do: false

  @impl true
  def to_entry(%Phoenix.Socket.Broadcast{payload: %{__oban__: true, job: job, event: event}}) do
    now = DateTime.utc_now()

    %{
      id: "oban-#{job.id}-#{event}-#{DateTime.to_unix(now)}",
      resource_label: gettext("Job"),
      action: event,
      severity: severity_for(event),
      badge_label: gettext("WORKER"),
      badge_tone: :violet,
      # A job is not a create/update/destroy of content, so it carries no content tone and the
      # timeline colours it by :severity — but the key is still stated, because every entry
      # carries every key (`MishkaCmsCore.Activity.Helpers.entry_keys/0`).
      tone: nil,
      inserted_at: now,
      source_id: to_string(job.id),
      site_id: job_site_id(job),
      user_id: actor_id(job.args),
      worker: job.worker,
      message: message_for(job, event, UnionSource.all())
    }
  end

  def to_entry(_), do: nil

  @impl true
  def initial_fetch(scope, limit) do
    case Helpers.reach(scope[:current_user]) do
      :nothing -> []
      reach -> fetch(site_of(reach), scope, limit)
    end
  end

  @doc """
  How many jobs `viewer` may see that failed and wait to be tried again or were given up on
  (`retryable` and `discarded`): every site's for a master, their own site's for a site user, and 0
  for no viewer. One count query; the top bar's bell shows it as the core's own item
  (`MishkaCmsCore.Layouts.TopbarNeeds`). A job an admin skipped (`MishkaCmsCore.Skip`) is not
  counted.

  Options: `states:` the job states counted (`["retryable", "discarded"]` by default) and `since:`
  (a `DateTime`), only the jobs that failed from then on: a discarded job by when it was given up
  on, a retryable one by its last try. The sidebar's status row counts the jobs given up on in its
  window so (`MishkaCmsCore.Layouts.SidebarStatus.FailedJobs`).
  """
  @spec failed_count(map() | nil, keyword()) :: non_neg_integer()
  def failed_count(viewer, opts \\ []) do
    states = Keyword.get(opts, :states, ["retryable", "discarded"])

    case Helpers.reach(viewer) do
      :nothing ->
        0

      reach ->
        query =
          from(j in Oban.Job, where: j.state in ^states, select: count())
          |> MishkaCmsCore.Skip.not_skipped()
          |> filter_site(site_of(reach))
          |> failed_since(opts[:since])

        Oban.Repo.one(Oban.config(), query) || 0
    end
  end

  @typedoc """
  Who runs a job: the core (`id` `"cms"`, `app` `nil`), which is also every job of the host and of a
  library, or one extension registered on `installer:extension:install`
  (`MishkaCmsCore.Install.Extensions`), named by its OTP app and its label there.
  """
  @type owner :: %{id: String.t(), label: String.t(), app: atom() | nil}

  @doc """
  Who may own a job, the core first, then every extension registered on
  `installer:extension:install` (`MishkaCmsCore.Install.Extensions.installable/0`), in the order
  they are offered. Registering is all an extension does to get its own: nothing is listed here.
  """
  @spec owners() :: [owner()]
  def owners do
    extensions =
      for %{app: app, key: key, label: label} <- Extensions.installable(),
          is_atom(app) and not is_nil(app),
          do: %{id: key, label: Helpers.translate(label), app: app}

    [%{id: @core_owner, label: gettext("CMS"), app: nil} | extensions]
  end

  @doc """
  The failed jobs `viewer` may see, counted as `failed_count/2` counts them (skipped ones left out,
  a site user's own site, a master's every site), by who runs them and how they failed: a map of
  each owner's `id` to `%{discarded: n, retryable: n}`, a job given up on and one waiting for its
  next try. An owner with no failed job is not in it.

  A job belongs to the extension whose OTP app holds its worker module
  (`Application.spec(app, :modules)`), and to the core when none does. One grouped query, by worker
  and state, whatever the number of extensions; the workers are matched to their owner after it.
  """
  @spec failed_by_owner(map() | nil, [owner()]) :: %{
          optional(String.t()) => %{discarded: non_neg_integer(), retryable: non_neg_integer()}
        }
  def failed_by_owner(viewer, owners \\ owners()) do
    case Helpers.reach(viewer) do
      :nothing ->
        %{}

      reach ->
        query =
          from(j in Oban.Job,
            where: j.state in ["retryable", "discarded"],
            group_by: [j.worker, j.state],
            select: {j.worker, j.state, count()}
          )
          |> MishkaCmsCore.Skip.not_skipped()
          |> filter_site(site_of(reach))

        apps = worker_apps(owners)
        ids = Map.new(owners, &{&1.app, &1.id})

        Oban.config()
        |> Oban.Repo.all(query)
        |> Enum.reduce(%{}, fn {worker, state, count}, acc ->
          id = Map.get(ids, Map.get(apps, worker), @core_owner)
          counts = Map.get(acc, id, %{discarded: 0, retryable: 0})
          Map.put(acc, id, Map.update!(counts, state_key(state), &(&1 + count)))
        end)
    end
  end

  defp state_key("discarded"), do: :discarded
  defp state_key("retryable"), do: :retryable

  @doc """
  The workers `owner_id` runs, as the activity log narrows its job rows to one owner
  (`MishkaCmsCore.Activity.Query`): `{:only, workers}` for an extension, the modules of its OTP app
  as Oban names them; `{:except, workers}` for the core, every extension's; `nil` for an id no
  owner has, which narrows nothing.
  """
  @spec owner_workers(String.t() | nil, [owner()]) ::
          {:only, [String.t()]} | {:except, [String.t()]} | nil
  def owner_workers(owner_id, owners \\ owners())

  def owner_workers(@core_owner, owners),
    do: {:except, owners |> worker_apps() |> Map.keys()}

  def owner_workers(owner_id, owners) when is_binary(owner_id) do
    case Enum.find(owners, &(&1.id == owner_id and not is_nil(&1.app))) do
      %{app: app} -> {:only, app_workers(app)}
      nil -> nil
    end
  end

  def owner_workers(_owner_id, _owners), do: nil

  @doc "The `id` of the owner of `worker` (a worker as Oban names it) among `owners`."
  @spec owner_of(String.t() | nil, [owner()]) :: String.t()
  def owner_of(worker, owners \\ owners()) do
    Enum.find_value(owners, @core_owner, fn
      %{app: nil} -> nil
      %{app: app, id: id} -> if worker in app_workers(app), do: id
    end)
  end

  defp worker_apps(owners) do
    for %{app: app} when not is_nil(app) <- owners,
        worker <- app_workers(app),
        into: %{},
        do: {worker, app}
  end

  defp app_workers(app) do
    for module <- Application.spec(app, :modules) || [],
        do: module |> Atom.to_string() |> String.replace_prefix("Elixir.", "")
  end

  @doc """
  Skips the failed job `job_id` for `viewer`: it is not tried again (a job waiting for its next try
  is cancelled, one given up on stays so), it keeps `reason` (trimmed, at most
  `MishkaCmsCore.Skip.reason_max/0` characters, optional), who skipped it and when in its
  `meta["skipped"]`, and `MishkaCmsCore.Skip.changed/1` tells the rest of the CMS.

  The viewer needs the activity log's permission (`admin:dashboard:runtime:activity`) and reaches
  only the jobs it may see: a master every job, a site admin those of their own site. Only a
  failed job (`retryable` or `discarded`) that is not skipped yet may be skipped. Answers
  `{:ok, job}` with the job as it is now, or `{:error, :forbidden | :not_found | :not_failed}`.
  """
  @spec skip(map() | nil, integer() | String.t(), term()) ::
          {:ok, Oban.Job.t()} | {:error, :forbidden | :not_found | :not_failed}
  def skip(viewer, job_id, reason) do
    with {:ok, job} <- reach_job(viewer, job_id),
         true <- job.state in ["retryable", "discarded"] and not Skip.skipped_job?(job),
         mark = Skip.mark(viewer, reason),
         1 <- Skip.skip_jobs(one_job(job.id), mark) do
      announce(job, true, mark)
    else
      {:error, reason} -> {:error, reason}
      _not_failed -> {:error, :not_failed}
    end
  end

  @doc """
  Brings back the skipped job `job_id` for `viewer`, under the same rules as `skip/3`: the mark is
  taken off and a job the skip cancelled is a job given up on again (`discarded`), so it counts as
  failed again and waits for a person; it is not run by itself. Answers `{:ok, job}` or
  `{:error, :forbidden | :not_found | :not_skipped}`.
  """
  @spec bring_back(map() | nil, integer() | String.t()) ::
          {:ok, Oban.Job.t()} | {:error, :forbidden | :not_found | :not_skipped}
  def bring_back(viewer, job_id) do
    with {:ok, job} <- reach_job(viewer, job_id),
         true <- Skip.skipped_job?(job),
         1 <- Skip.bring_back_jobs(one_job(job.id)) do
      announce(job, false, Skip.mark(viewer, nil))
    else
      {:error, reason} -> {:error, reason}
      _not_skipped -> {:error, :not_skipped}
    end
  end

  @doc """
  The job id an activity entry of a job stands for (its id is `"oban-<job id>-…"`), or `nil` for
  any other entry.
  """
  @spec job_id(String.t()) :: pos_integer() | nil
  def job_id("oban-" <> rest) do
    case Integer.parse(rest) do
      {id, _rest} when id > 0 -> id
      _not_a_job -> nil
    end
  end

  def job_id(_entry_id), do: nil

  defp reach_job(viewer, job_id) do
    with true <- MishkaCmsCore.Settings.permitted?(%{permission: @skip_permission}, viewer),
         {:ok, id} <- cast_job_id(job_id),
         %Oban.Job{} = job <- read_job(id, Helpers.reach(viewer)) do
      {:ok, job}
    else
      false -> {:error, :forbidden}
      _none -> {:error, :not_found}
    end
  end

  defp read_job(_id, :nothing), do: nil

  defp read_job(id, reach) do
    query = id |> one_job() |> filter_site(site_of(reach))
    Oban.Repo.one(Oban.config(), query)
  end

  defp one_job(id), do: from(j in Oban.Job, where: j.id == ^id)

  defp cast_job_id(id) when is_integer(id) and id > 0, do: {:ok, id}

  defp cast_job_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} when id > 0 -> {:ok, id}
      _not_an_id -> :error
    end
  end

  defp cast_job_id(_id), do: :error

  defp announce(job, skipped?, mark) do
    Skip.changed(%{
      source: @skip_source,
      id: to_string(job.id),
      site_id: job_site_id(job),
      skipped?: skipped?,
      reason: mark.skip_reason,
      actor_id: mark.skipped_by_id
    })

    {:ok, Oban.Repo.one(Oban.config(), one_job(job.id))}
  end

  defp failed_since(query, nil), do: query

  defp failed_since(query, %DateTime{} = since),
    do: where(query, [j], coalesce(j.discarded_at, j.attempted_at) >= ^since)

  defp fetch(site_id, scope, limit) do
    base =
      from j in Oban.Job,
        where:
          j.state in ["completed", "discarded", "retryable"] or
            (j.state == "cancelled" and fragment("coalesce(?, '{}'::jsonb) \\? 'skipped'", j.meta)),
        order_by: [desc: coalesce(j.completed_at, coalesce(j.discarded_at, j.inserted_at))],
        limit: ^limit

    base
    |> filter_site(site_id)
    |> filter_resources(scope_resources(scope))
    |> Oban.config().repo.all()
    |> Enum.map(&row_to_entry/1)
  end

  defp filter_site(query, nil), do: query

  defp filter_site(query, site_id) do
    where(
      query,
      [j],
      fragment("COALESCE(?->>'site_id', ?#>>'{data,site_id}') = ?", j.args, j.args, ^site_id)
    )
  end

  defp filter_resources(query, nil), do: query

  defp filter_resources(query, modules) do
    where(query, [j], fragment("?->>'resource'", j.args) in ^modules)
  end

  @doc """
  Build an entry map from a unified `MishkaCmsCore.Activity.Query` SQL row (the
  DB-side merge path). The row carries `worker`, the job `state`, and `args`, so
  it reuses the same event/severity/message derivation as the in-memory path. `sources` are the
  union sources asked for the worker's words (`worker_label/2`), read once for a page of rows.
  """
  def entry_from_row(row, sources \\ UnionSource.all()) do
    event = state_event(row["action"])
    {mark, args} = Map.pop(row["payload"] || %{}, @skip_key)
    job = %{worker: row["resource"], args: args}

    %{
      id: "oban-#{row["source_id"]}-#{event}",
      resource_label: gettext("Job"),
      action: event,
      severity: severity_for(event),
      badge_label: gettext("WORKER"),
      badge_tone: :violet,
      # A job is not a create/update/destroy of content, so it carries no content tone and the
      # timeline colours it by :severity — but the key is still stated, because every entry
      # carries every key (`MishkaCmsCore.Activity.Helpers.entry_keys/0`).
      tone: nil,
      inserted_at: Helpers.to_datetime(row["inserted_at"]),
      source_id: row["source_id"],
      site_id: row["site_id"],
      user_id: row["user_id"],
      worker: row["resource"],
      message: message_for(job, event, sources),
      skip_reason: skip_reason(mark)
    }
  end

  @doc false
  @spec skip_key() :: String.t()
  def skip_key, do: @skip_key

  # WHO CAUSED THE JOB. `SendToOban.build_job_args/2` stamps the acting user into the args; a job
  # nobody triggered carries none and stays "System", which is what it is. Args come back from the
  # database as JSON (and Oban's inline engine recodes them the same way), so the key is a string.
  defp actor_id(%{"actor_id" => actor_id}), do: actor_id
  defp actor_id(_args), do: nil

  defp state_event("completed"), do: :completed
  defp state_event("discarded"), do: :discarded
  defp state_event("retryable"), do: :retryable
  defp state_event("skipped"), do: :skipped
  defp state_event(other), do: Helpers.action_atom(other)

  defp row_to_entry(job) do
    event = job_event(job)

    %{
      id: "oban-#{job.id}-#{event}",
      resource_label: gettext("Job"),
      action: event,
      severity: severity_for(event),
      badge_label: gettext("WORKER"),
      badge_tone: :violet,
      # A job is not a create/update/destroy of content, so it carries no content tone and the
      # timeline colours it by :severity — but the key is still stated, because every entry
      # carries every key (`MishkaCmsCore.Activity.Helpers.entry_keys/0`).
      tone: nil,
      inserted_at: job.completed_at || job.discarded_at || job.inserted_at,
      source_id: to_string(job.id),
      site_id: job_site_id(job),
      user_id: actor_id(job.args),
      worker: job.worker,
      message: message_for(job, event, UnionSource.all()),
      skip_reason: skip_reason(job.meta["skipped"])
    }
  end

  defp skip_reason(%{"reason" => reason}) when is_binary(reason), do: reason
  defp skip_reason(_mark), do: nil

  defp job_event(%{meta: %{"skipped" => %{}}}), do: :skipped
  defp job_event(%{state: "completed"}), do: :completed
  defp job_event(%{state: "discarded"}), do: :discarded
  defp job_event(%{state: "retryable"}), do: :retryable
  defp job_event(%{state: state}) when is_binary(state), do: Helpers.action_atom(state)
  defp job_event(_), do: :unknown

  defp severity_for(:exception), do: :error
  defp severity_for(:discarded), do: :error
  defp severity_for(:retryable), do: :warn
  defp severity_for(:skipped), do: :skipped
  defp severity_for(_), do: :info

  defp message_for(%{worker: worker} = job, event, sources) when is_binary(worker) do
    short = worker_label(worker, sources)

    case job_detail(job, event) do
      nil -> job_message(short, event)
      detail -> gettext("{$job} — {$detail}", job: job_message(short, event), detail: detail)
    end
  end

  defp message_for(_job, event, _sources), do: gettext("Job {$event}", event: event)

  @doc """
  How a job's `worker` (the module name as Oban stores it) reads in the log: the words the first of
  `sources` that names it gives (`MishkaCmsCore.Activity.Behaviours.UnionSource` `job_label/1`),
  else the worker's own name in words. The name is its last two parts with `Worker`, `Scheduler`
  and `AshOban` left out (its one part before a bare `Worker`), the first part naming what the job
  is about and the second what it does: `"MyShop.Customer.ProviderNameWorker"` reads as
  "Customer: provider name", `"MyShop.OutgoingDelivery.Worker"` as "Outgoing delivery", and a
  second part that starts with
  the first says it alone (`"MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker"` reads as
  "Runtime compiler").
  """
  @spec worker_label(String.t(), [module()]) :: String.t()
  def worker_label(worker, sources \\ UnionSource.all()) when is_binary(worker),
    do: UnionSource.job_label(worker, sources) || worker_words(worker)

  defp worker_words(worker) do
    parts = worker |> String.trim_leading("Elixir.") |> String.split(".")

    parts
    |> Enum.reject(&(&1 in @job_parts))
    |> Enum.map(&part_words/1)
    |> Enum.reject(&(&1 == []))
    |> Enum.take(-named_parts(List.last(parts)))
    |> worker_sentence(worker)
  end

  defp named_parts(last) when last in @job_parts, do: 1
  defp named_parts(_last), do: 2

  defp part_words(part) do
    part
    |> Macro.underscore()
    |> String.split("_", trim: true)
    |> Enum.reject(&(&1 in @job_words))
  end

  defp worker_sentence([], worker), do: worker
  defp worker_sentence([name], _worker), do: sentence(name)

  defp worker_sentence([about, name], _worker) do
    case List.starts_with?(name, about) do
      true -> sentence(name)
      false -> sentence(about) <> ": " <> Enum.join(name, " ")
    end
  end

  defp sentence(words), do: words |> Enum.join(" ") |> String.capitalize()

  defp job_message(worker, :start), do: gettext("{$worker} start", worker: worker)
  defp job_message(worker, :stop), do: gettext("{$worker} stop", worker: worker)
  defp job_message(worker, :exception), do: gettext("{$worker} exception", worker: worker)
  defp job_message(worker, :completed), do: gettext("{$worker} completed", worker: worker)
  defp job_message(worker, :discarded), do: gettext("{$worker} discarded", worker: worker)
  defp job_message(worker, :retryable), do: gettext("{$worker} retryable", worker: worker)
  defp job_message(worker, :skipped), do: gettext("{$worker} skipped", worker: worker)

  defp job_message(worker, event),
    do: gettext("{$worker} {$event}", worker: worker, event: event)

  defp job_detail(%{args: %{"transition" => transition, "site_name" => name}}, event)
       when is_binary(name) do
    site_runtime_message(name, transition, event)
  end

  defp job_detail(%{args: %{"site_name" => name, "modules" => modules}}, event)
       when is_binary(name) and is_list(modules) do
    if done?(event),
      do: gettext("Site \"{$name}\" torn down", name: name),
      else: gettext("Site \"{$name}\" tearing down", name: name)
  end

  defp job_detail(%{args: args}, event) when is_map(args) do
    subject =
      [short_resource(args["resource"]), quoted_title(args["data"])]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" ")

    case action_message(subject, args, event) do
      "" -> nil
      detail -> detail
    end
  end

  defp job_detail(_, _), do: nil

  defp site_runtime_message(name, "recompile", event) do
    if done?(event),
      do: gettext("Site \"{$name}\" recompiled", name: name),
      else: gettext("Site \"{$name}\" recompiling", name: name)
  end

  defp site_runtime_message(name, "purge", event) do
    if done?(event),
      do: gettext("Site \"{$name}\" disabled", name: name),
      else: gettext("Site \"{$name}\" disabling", name: name)
  end

  defp site_runtime_message(name, "rename", event) do
    if done?(event),
      do: gettext("Site \"{$name}\" renamed", name: name),
      else: gettext("Site \"{$name}\" renaming", name: name)
  end

  defp site_runtime_message(name, "provision", event) do
    if done?(event),
      do: gettext("Site \"{$name}\" given its sign-in pages", name: name),
      else: gettext("Site \"{$name}\" getting its sign-in pages", name: name)
  end

  defp site_runtime_message(name, other, _event),
    do: gettext("Site \"{$name}\" {$transition}", name: name, transition: other)

  defp action_message(subject, %{"action" => _} = args, event) do
    cond do
      purge_job?(args) -> purge_message(subject, done?(event))
      compile_job?(args) -> compile_message(subject, done?(event))
      true -> Enum.join(Enum.reject([subject, args["action"]], &(&1 in [nil, ""])), " ")
    end
  end

  defp action_message(subject, _args, _event), do: subject

  defp purge_message("", true), do: gettext("purged")
  defp purge_message("", false), do: gettext("purging")
  defp purge_message(subject, true), do: gettext("{$subject} purged", subject: subject)
  defp purge_message(subject, false), do: gettext("{$subject} purging", subject: subject)

  defp compile_message("", true), do: gettext("compiled")
  defp compile_message("", false), do: gettext("compiling")
  defp compile_message(subject, true), do: gettext("{$subject} compiled", subject: subject)
  defp compile_message(subject, false), do: gettext("{$subject} compiling", subject: subject)

  defp done?(event), do: event in [:stop, :completed]

  defp purge_job?(%{"action" => "destroy", "data" => %{}}), do: true
  defp purge_job?(%{"action" => "update", "data" => %{"active" => false}}), do: true
  defp purge_job?(_), do: false

  defp compile_job?(%{"action" => action, "data" => %{"active" => true} = data})
       when action in ["create", "update", "unarchive"],
       do: Map.get(data, "precompile", true) == true

  defp compile_job?(_), do: false

  defp short_resource(nil), do: nil

  defp short_resource(resource) when is_binary(resource),
    do: resource |> String.split(".") |> List.last()

  defp short_resource(_), do: nil

  defp quoted_title(%{} = data) do
    case data["title"] || data["name"] || data["site_name"] do
      nil -> nil
      title -> "\"#{title}\""
    end
  end

  defp quoted_title(_), do: nil

  defp job_site_id(%{args: %{"site_id" => site_id}}) when is_binary(site_id), do: site_id

  defp job_site_id(%{args: %{"data" => %{"site_id" => site_id}}}) when is_binary(site_id),
    do: site_id

  defp job_site_id(_), do: nil

  defp job_resource(%{args: %{"resource" => resource}}) when is_binary(resource), do: resource
  defp job_resource(_), do: nil

  defp site_of({:site, site_id}), do: site_id
  defp site_of(:everything), do: nil

  defp scope_resources(%{resources: list}) when is_list(list) and list != [],
    do: Enum.map(list, &inspect/1)

  defp scope_resources(_), do: nil
end
