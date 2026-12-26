# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.Query do
  @moduledoc """
  DB-side merge for the unified activity log. Builds one `UNION ALL` across every
  discovered AshPaperTrail version table, AshEvents event-log table, and the
  `oban_jobs` table, then lets Postgres do the filtering, ordering and pagination
  in a single round-trip — instead of fetching a wide window from each source and
  merging in memory.

  ## Why it is shaped this way (so indexes are actually usable)

  Every filter and the `ORDER BY … LIMIT` are pushed DOWN into each branch, and
  the branch caps itself at `offset + limit` rows. The global top-K can only come
  from each branch's own top-K, so merging the per-branch tops and re-sorting a
  tiny set is correct. This lets each branch use an index:

    * tenant scope is `site_id = $1::uuid` (raw uuid, NOT a text cast) so the
      `(site_id, version_inserted_at)` composite index is reachable;
    * `ORDER BY version_inserted_at DESC LIMIT k` rides that index (a bare
      `(version_inserted_at)` index serves the master path, where there is no
      site filter), instead of a Seq Scan + Sort over the whole table;
    * `kind` selects which branches run; `severity` is a branch-level predicate
      (and whole branches are skipped when they cannot match, e.g. version/event
      branches for `severity = "error"`).

  No `COUNT(*) OVER ()`: the `:load_more` table never needs an exact total
  (gervaz derives `more?` from Ash's page_size+1 extra row), and an exact count
  forces Postgres to materialise every matching row — defeating the early-LIMIT.
  `counts/1` is the deliberate exception — a separate, capped query for the page's
  KPI row, run off the render path, never joined onto `page/1`.

  Discovery is dynamic (`MishkaCmsCore.Activity.Discovery`): the query adapts to
  whatever extensions are installed, with no hardcoded resource or table names.
  Per-source presentation (label, message, badge, icon) is applied in Elixir over
  only the page's rows via each source's `entry_from_row/1`.

  A table of an extension's own joins the same UNION as one more branch: its owner registers a
  `MishkaCmsCore.Activity.Behaviours.UnionSource` on `activity:sources`, which writes the branch
  for each read with the public clause builders below and turns its rows into entries. The sources
  are asked once per read, so the branches a query runs and the rows it decodes agree. With none
  registered the log is the core's branches alone.

  The emails the CMS sent (`MishkaCmsCore.Mail.Delivery`) are one more core branch, kind `"email"`:
  a row about a record (`about_resource`, `about_id`) is filed under that record's resource, so the
  viewers of its area see it, and a row about nothing under `MishkaCmsCore.Mail.Delivery`, whose
  area is the settings'. The body of an email is never kept, so it is never read.

  ## One record's story

  `:about_id` (a record's uuid), `:recipient` (an address) and `:until` (a moment) narrow every
  branch to its rows about that record, to that address, or not newer than that moment
  (`scope_clause/2`); `:about_resource` is a hint that leaves out the version and draft tables of
  any other resource. A branch that keeps no record id or no address reads nothing for such a read,
  and a union source that does not narrow itself (`UnionSource` `scoped?/0`) is left out of it. Each
  is bound only when it is set, after the tenant's site, so a read that sets none is the plain log.
  An index on each record column keeps it cheap: the mail log's `(site_id, about_id)` and
  `(site_id, recipient, inserted_at)`, the core's version tables' `(version_source_id,
  version_inserted_at)`.

  See `MishkaCmsCore.Activity.ActivityEntry` (calls `page/1` from its manual read)
  and the source adapters `MishkaCmsCore.Activity.Sources.PaperTrail`,
  `MishkaCmsCore.Activity.Sources.EventLog`, `MishkaCmsCore.Activity.Sources.Oban`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.{Discovery, Helpers}
  alias MishkaCmsCore.Activity.Sources.{EventLog, Mail, Oban, RuntimeDraft, PaperTrail}
  alias MishkaCmsCore.Runtime.TimeZones

  require Logger

  @repo Application.compile_env!(:mishka_cms_core, :repo)

  # The runtime draft tables (Page/Layout/ErrorPage) merged into the unified log. `shared?` = the
  # table's `site_id` can be NULL (a global layout draft), so a tenant also sees global rows.
  @draft_tables [
    %{table: "page_drafts", module: "Elixir.MishkaCmsCore.Runtime.PageDraft", shared?: false},
    %{table: "layout_drafts", module: "Elixir.MishkaCmsCore.Runtime.LayoutDraft", shared?: true},
    %{
      table: "error_page_drafts",
      module: "Elixir.MishkaCmsCore.Runtime.ErrorPageDraft",
      shared?: false
    }
  ]

  @oban_table "oban_jobs"
  @mail_table "cms_mail_deliveries"
  @mail_resource "Elixir.MishkaCmsCore.Mail.Delivery"
  @skipped_job "COALESCE(meta, '{}'::jsonb) ? 'skipped'"
  # The `source` values the core's own branches write, which no union source may answer to.
  @core_sources ~w(version event draft job mail)
  @warn_actions "'destroy','master_destroy','permanent_destroy','master_permanent_destroy'"
  @default_limit 20
  # Per-branch LIMIT ceiling so a crafted huge page can't make each branch scan unbounded.
  @max_cap 10_000

  @doc """
  Runs the unified activity query for one page and returns the entry maps (the
  `MishkaCmsCore.Activity.ActivityEntry` shape), already ordered newest-first.

  Opts:
    * `:site_id`  — the one site to read; `nil` reads every site, which only a master's reach
      asks for (`MishkaCmsCore.Activity.Helpers.reach/1`)
    * `:kind`     — `"content"` | `"job"` | `"email"` | `nil`
    * `:severity` — `"info"` | `"warn"` | `"error"` | `"skipped"` | `nil`; `"error"` is the failed jobs
      no admin skipped, `"skipped"` the skipped ones (`MishkaCmsCore.Skip`), which only the core's
      job branch answers
    * `:resources` — `:all` (the default) or the `"Elixir.Module"` strings whose entries are shown,
      as `MishkaCmsCore.Activity.Helpers.resources_for/1` answers for a viewer
    * `:finished` — `"hide"` leaves out the jobs that finished well (`state = 'completed'`); any
      other value, or none, keeps them. `total/1` and `day_counts/1` take it too
    * `:about_id`, `:about_resource`, `:recipient`, `:until` — one record's story (see "One record's
      story")
    * `:owner` — the `id` of who runs the jobs read (`MishkaCmsCore.Activity.Sources.Oban.owners/0`):
      `"cms"` the core's, or an extension's OTP app; the read is then that owner's jobs alone, no
      content or email row. `total/1`, `counts/1` and `day_counts/1` take it too
    * `:limit`    — page size (Ash sets this to `page_size + 1` so `more?` works)
    * `:offset`   — page offset
  """
  def page(opts) do
    scope = scope(opts)
    kind = Map.get(opts, :kind)
    severity = Map.get(opts, :severity)
    shown = shown(opts)
    resource = blank(Map.get(opts, :resource))
    search = like(Map.get(opts, :search))
    limit = Map.get(opts, :limit, @default_limit)
    offset = Map.get(opts, :offset, 0)
    cap = min(offset + limit, @max_cap)

    scope
    |> branches(kind, severity, shown, UnionSource.all(), Map.get(opts, :search))
    |> run(scope, cap, limit, offset, resource, search)
  end

  @doc "The most rows any one branch is scanned for — a count that reaches it means \"or more\"."
  @spec max_cap() :: pos_integer()
  def max_cap, do: @max_cap

  @doc """
  How many entries `page/1` has to show, as `%{total: n, info: n, warn: n, error: n, skipped: n}` —
  the log's KPI row and its "showing 1–20 of N" label. A skipped job (`MishkaCmsCore.Skip`) counts
  under `skipped`, never under `error`.

  Takes the same opts as `page/1` minus `:severity`, `:limit` and `:offset`: each figure is a COUNT
  over the very same UNION, so a count always agrees with the list beside it. Like `page/1`, every
  branch is capped at `@max_cap`, so a log past that reports the cap rather than scanning forever.
  """
  @spec counts(map()) :: %{
          total: non_neg_integer(),
          info: non_neg_integer(),
          warn: non_neg_integer(),
          error: non_neg_integer(),
          skipped: non_neg_integer()
        }
  def counts(opts \\ %{}) do
    scope = scope(opts)
    kind = Map.get(opts, :kind)
    resource = blank(Map.get(opts, :resource))
    search = like(Map.get(opts, :search))
    shown = shown(opts)
    sources = UnionSource.all()

    %{total: nil, info: "info", warn: "warn", error: "error", skipped: "skipped"}
    |> Map.new(fn {key, severity} ->
      {key,
       scope
       |> branches(kind, severity, shown, sources, Map.get(opts, :search))
       |> count(scope, resource, search)}
    end)
  end

  @doc """
  How many entries match `opts` in total — what `page/1` is showing a window of.

  Same opts as `page/1` minus `:limit`/`:offset`. The read hands this to Ash as `full_count` so the
  table can say how far into the log a page reaches; `Ash.DataLayer.Simple` cannot count a manual
  read by itself. Capped like `page/1`, so a log past `@max_cap` reports the cap.
  """
  @spec total(map()) :: non_neg_integer()
  def total(opts \\ %{}) do
    scope = scope(opts)

    scope
    |> branches(
      Map.get(opts, :kind),
      Map.get(opts, :severity),
      shown(opts),
      UnionSource.all(),
      Map.get(opts, :search)
    )
    |> count(scope, blank(Map.get(opts, :resource)), like(Map.get(opts, :search)))
  end

  @doc """
  How many entries fall on each day, as `%{~D[2026-07-16] => 15}` — the "15 events" beside a day's
  heading in the timeline.

  A day is the one of the clock the process tells time on (`MishkaCmsCore.Runtime.TimeZones.current/0`),
  as the headings are. Takes the same opts as `counts/1`. One GROUP BY over the same UNION, so the figure is the day's REAL
  total rather than however much of that day happens to be loaded — the log pages with `load_more`, and
  a heading that counted only the loaded rows would keep changing as you scroll.
  """
  @spec day_counts(map()) :: %{Date.t() => non_neg_integer()}
  def day_counts(opts \\ %{}) do
    scope = scope(opts)
    kind = Map.get(opts, :kind)
    resource = blank(Map.get(opts, :resource))
    search = like(Map.get(opts, :search))

    scope
    |> branches(
      kind,
      Map.get(opts, :severity),
      shown(opts),
      UnionSource.all(),
      Map.get(opts, :search)
    )
    |> per_day(scope, resource, search)
  end

  defp per_day(%{sql: []}, _scope, _resource, _search), do: %{}

  # sobelow_skip ["SQL.Query"]
  defp per_day(union, scope, resource, search) do
    params = params([@max_cap, @max_cap, 0, resource, search], scope, union)

    sql = """
    SELECT quarter, COUNT(*) FROM (
      SELECT floor(extract(epoch FROM inserted_at) / 900)::bigint AS quarter FROM (
      #{Enum.join(union.sql, "\n  UNION ALL\n")}
      ) t
      LIMIT $2 OFFSET $3
    ) capped
    GROUP BY quarter
    """

    case Ecto.Adapters.SQL.query(@repo, sql, params) do
      {:ok, %{rows: rows}} -> rows |> Enum.map(&List.to_tuple/1) |> TimeZones.day_totals()
      other -> log_failure("sparkline", other, %{})
    end
  end

  defp count(%{sql: []}, _scope, _resource, _search), do: 0

  # Same param shape as `run/7` — the branches read $1/$4/$5/$6, and the LIMIT/OFFSET keeps $2/$3
  # referenced so Postgres can still infer their types (they are positional, so neither can be
  # skipped). The limit doubles as the cap: a log past `@max_cap` reports the cap.
  # Only a table name or this module's own SQL is interpolated; values are bound parameters.
  # sobelow_skip ["SQL.Query"]
  defp count(union, scope, resource, search) do
    sql = """
    SELECT COUNT(*) FROM (
      SELECT 1 FROM (
      #{Enum.join(union.sql, "\n  UNION ALL\n")}
      ) t
      LIMIT $2 OFFSET $3
    ) capped
    """

    params = params([@max_cap, @max_cap, 0, resource, search], scope, union)

    case Ecto.Adapters.SQL.query(@repo, sql, params) do
      {:ok, %{rows: [[total]]}} -> total
      other -> log_failure("count", other, 0)
    end
  end

  @doc """
  Bulk-resolve actor `user_id`s to `%{email, site_id}` in ONE query — so the table's
  actor column doesn't `Ash.get` per row (an N+1 that also dragged in the user's
  permissions/site loads). `id = ANY($1::text[]::uuid[])` keeps the param text
  (Postgrex-friendly) while comparing against the un-cast uuid pkey.

  Scoped to the `viewer`: a site user loads only its own site's users, so another
  site's or a master's email never reaches the request. A master (a user whose
  `site_id` is nil) loads any actor. No viewer, or anything that is not a user,
  loads nothing. `MishkaCmsCore.Activity.Helpers.actor_labels/2` names the rest.
  """
  def actor_emails(user_ids, viewer \\ nil)
  def actor_emails([], _viewer), do: %{}

  def actor_emails(user_ids, %{site_id: site_id}) when is_binary(site_id) do
    sql =
      "SELECT id::text, email::text, site_id::text FROM users " <>
        "WHERE id = ANY($1::text[]::uuid[]) AND site_id = $2::text::uuid"

    decode_emails(sql, [user_ids, site_id])
  end

  def actor_emails(user_ids, %{site_id: nil}) do
    sql =
      "SELECT id::text, email::text, site_id::text FROM users WHERE id = ANY($1::text[]::uuid[])"

    decode_emails(sql, [user_ids])
  end

  def actor_emails(_user_ids, _nobody), do: %{}

  # sobelow_skip ["SQL.Query"]
  defp decode_emails(sql, params) do
    case Ecto.Adapters.SQL.query(@repo, sql, params) do
      {:ok, %{rows: rows}} ->
        Map.new(rows, fn [id, email, site_id] -> {id, %{email: email, site_id: site_id}} end)

      other ->
        log_failure("actors", other, %{})
    end
  end

  @doc "Bulk-resolve site `id`s to their name in ONE query (archived included)."
  def site_names([]), do: %{}

  # sobelow_skip ["SQL.Query"]
  def site_names(site_ids) do
    sql = "SELECT id::text, name FROM sites WHERE id = ANY($1::text[]::uuid[])"

    case Ecto.Adapters.SQL.query(@repo, sql, [site_ids]) do
      {:ok, %{rows: rows}} -> Map.new(rows, fn [id, name] -> {id, name} end)
      other -> log_failure("sites", other, %{})
    end
  end

  # THE BRANCHES OF ONE READ, with what the query needs beside them: `params`, the union sources'
  # own parameters, which follow the shared ones, and `sources`, the source behind each `source`
  # value a row can come back with.
  #
  # A Skipped read is the core's jobs alone: no content row is skipped, and a union source is not
  # asked, because its branch knows only the severities `UnionSource` names. A read whose record id
  # is not a uuid (`scope/1`) reaches no row at all.
  defp branches(%{none?: true}, _kind, _severity, _shown, _union_sources, _search),
    do: %{sql: [], params: [], sources: %{}}

  defp branches(scope, kind, severity, shown, union_sources, search) do
    all? = is_nil(scope.owner)
    content? = kind in [nil, "content"] and severity != "skipped" and all?
    mail? = kind in [nil, "email"] and severity != "skipped" and all?
    job? = kind in [nil, "job"] and is_nil(scope.about_id) and is_nil(scope.recipient)

    union =
      if content?,
        do: union_branches(union_sources, scope, severity, shown, search),
        else: %{sql: [], params: [], sources: %{}}

    sql =
      []
      |> maybe_concat(content?, fn -> version_branches(scope, severity, shown) end)
      |> maybe_concat(content?, fn -> event_branches(scope, severity, shown) end)
      |> maybe_concat(content?, fn -> draft_branches(scope, severity, shown) end)
      |> Enum.concat(union.sql)
      |> maybe_concat(mail?, fn -> mail_branches(scope, severity, shown) end)
      |> maybe_concat(job?, fn -> oban_branches(scope, severity, shown) end)

    %{union | sql: sql}
  end

  # $1-$5 are every read's; then the scope's own values, each only when it is set (`scope/1`),
  # because Postgres has to infer a type for every parameter it is sent. A union source's own come
  # after.
  defp params(shared, scope, union), do: shared ++ scope.params ++ union.params

  # WHAT ONE READ IS NARROWED TO, and where each value sits: the tenant's site at `$6` when a site is
  # read (`version_site_clause/2` names it), then the record's id, the address and the moment, each
  # bound only when it is set. A record id that is no uuid narrows the read to nothing.
  defp scope(opts) do
    about_id = Map.get(opts, :about_id)

    {owner, workers} = owner(Map.get(opts, :owner))

    values = [
      site: Map.get(opts, :site_id),
      about_id: uuid(about_id),
      recipient: blank(Map.get(opts, :recipient)),
      until: until(Map.get(opts, :until)),
      workers: workers
    ]

    {params, positions, _next} =
      Enum.reduce(values, {[], %{}, 6}, fn
        {_key, nil}, acc ->
          acc

        {key, value}, {params, positions, n} ->
          {params ++ [value], Map.put(positions, key, "$#{n}"), n + 1}
      end)

    %{
      site_id: values[:site],
      about_id: values[:about_id],
      about_resource: about_resource(Map.get(opts, :about_resource)),
      recipient: values[:recipient],
      until: values[:until],
      params: params,
      positions: positions,
      next: 6 + length(params),
      none?: about_id not in [nil, ""] and is_nil(values[:about_id]),
      finished: finished(Map.get(opts, :finished)),
      owner: owner
    }
  end

  # WHOSE JOBS, when the read names an owner (`Sources.Oban.owner_workers/2`): an extension's
  # workers, or for the core every worker but theirs. An id no owner has narrows nothing.
  defp owner(owner_id) when is_binary(owner_id) and owner_id != "",
    do: Oban.owner_workers(owner_id) || {nil, nil}

  defp owner(_none), do: {nil, nil}

  defp owner_clause(%{owner: :only, positions: %{workers: at}}),
    do: " AND worker::text = ANY(#{at}::text[])"

  defp owner_clause(%{owner: :except, positions: %{workers: at}}),
    do: " AND NOT (worker::text = ANY(#{at}::text[]))"

  defp owner_clause(_scope), do: ""

  defp finished("hide"), do: :hide
  defp finished(_shown), do: :show

  defp uuid(value) when is_binary(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp uuid(_value), do: nil

  defp until(%DateTime{} = at),
    do: at |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_naive() |> NaiveDateTime.to_iso8601()

  defp until(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at)
  defp until(_none), do: nil

  defp about_resource(module) when is_atom(module) and not is_nil(module),
    do: about_resource(to_string(module))

  defp about_resource(module) when is_binary(module),
    do: if(valid_module?(module), do: module)

  defp about_resource(_none), do: nil

  @doc """
  The predicate that narrows a branch to one record's story (see "One record's story"): its rows
  about the read's `about_id`, to its `recipient` and not newer than its `until`. `exprs` names the
  branch's SQL for each: `record:` a uuid column of the record the row is about (or a list of them,
  any of which may name it: an event's own record or the record it belongs to), `record_text:` the
  same as text, `recipient:` a text column of an address and `at:` the row's timestamp. A read that
  sets a value the branch has no column for gets ` AND FALSE`; a read that sets none, `""`. A clause
  builder for a union source's branch; the values are the read's parameters, never text in the SQL.
  """
  @spec scope_clause(map(), keyword()) :: String.t()
  def scope_clause(read, exprs) do
    positions = Map.get(read, :positions, %{})

    [
      record_clause(positions[:about_id], exprs[:record], exprs[:record_text]),
      recipient_clause(positions[:recipient], exprs[:recipient]),
      until_clause(positions[:until], exprs[:at])
    ]
    |> Enum.join()
  end

  defp record_clause(nil, _uuid, _text), do: ""
  defp record_clause(at, uuid, _text) when is_binary(uuid), do: " AND #{uuid} = #{at}::text::uuid"

  defp record_clause(at, [_ | _] = uuids, _text),
    do: " AND (" <> Enum.map_join(uuids, " OR ", &"#{&1} = #{at}::text::uuid") <> ")"

  defp record_clause(at, nil, text) when is_binary(text), do: " AND #{text} = #{at}::text"
  defp record_clause(_at, _uuid, _text), do: " AND FALSE"

  defp recipient_clause(nil, _expr), do: ""
  defp recipient_clause(at, expr) when is_binary(expr), do: " AND #{expr} = #{at}::text"
  defp recipient_clause(_at, _expr), do: " AND FALSE"

  defp until_clause(nil, _expr), do: ""
  defp until_clause(at, expr) when is_binary(expr), do: " AND #{expr} <= #{at}::text::timestamp"
  defp until_clause(_at, _expr), do: " AND FALSE"

  # A scoped read asks only the sources that narrow themselves by it.
  defp scoped?(%{about_id: nil, recipient: nil, until: nil}), do: false
  defp scoped?(_scope), do: true

  # EACH SOURCE IS ASKED FOR ITS BRANCH ON ITS OWN, so one that raises or answers something else is
  # left out of this read alone, and the log keeps every other source.
  defp union_branches(sources, scope, severity, shown, search) do
    sources
    |> Enum.filter(&(not scoped?(scope) or UnionSource.scoped?(&1)))
    |> Enum.reduce(%{sql: [], params: [], sources: %{}}, fn source, union ->
      read = %{
        site_id: scope.site_id,
        severity: severity,
        shown: shown,
        about_id: scope.about_id,
        about_resource: scope.about_resource,
        recipient: scope.recipient,
        until: scope.until,
        positions: scope.positions,
        first_param: scope.next + length(union.params)
      }

      case union_branch(source, read, search) do
        {:ok, {sql, params}} ->
          %{
            sql: union.sql ++ [sql],
            params: union.params ++ params,
            sources: Map.put(union.sources, source.id(), source)
          }

        :none ->
          union

        {:error, reason} ->
          Logger.error(
            "[Activity.Query] #{inspect(source)} gave no branch, its rows are left out: " <>
              inspect(reason)
          )

          union
      end
    end)
  end

  defp union_branch(source, read, search) do
    id = source.id()

    if id in @core_sources or not valid_ident?(id) do
      {:error, {:source_id_not_allowed, id}}
    else
      read = Map.put(read, :search_actions, UnionSource.search_actions(source, search))

      case source.union_branch(read) do
        {sql, params} = branch when is_binary(sql) and is_list(params) -> {:ok, branch}
        nil -> :none
        other -> {:error, {:not_a_branch, other}}
      end
    end
  rescue
    error -> {:error, error}
  end

  # WHOSE ENTRIES A VIEWER'S LOG SHOWS: `:all`, or only those of the resources named. A name is a
  # module string, checked by `valid_module?/1` before it is written into the SQL.
  defp shown(opts) do
    case Map.get(opts, :resources, :all) do
      :all -> :all
      resources when is_list(resources) -> Enum.filter(resources, &valid_module?/1)
    end
  end

  @doc """
  The predicate that keeps a branch to the resources a viewer may see: nothing for `:all`, and
  otherwise `expr` (the SQL of the row's resource module name) among `resources`, which `page/1`
  has already checked are module names. A clause builder for a union source's branch.
  """
  @spec shown_clause(String.t(), :all | [String.t()]) :: String.t()
  def shown_clause(_expr, :all), do: ""
  def shown_clause(_expr, []), do: " AND FALSE"

  def shown_clause(expr, resources),
    do: " AND #{expr} IN (#{Enum.map_join(resources, ", ", &"'#{&1}'")})"

  defp maybe_concat(acc, true, fun), do: acc ++ fun.()
  defp maybe_concat(acc, false, _fun), do: acc

  defp version_branches(_scope, "error", _shown), do: []

  defp version_branches(%{recipient: recipient}, _severity, _shown) when is_binary(recipient),
    do: []

  defp version_branches(scope, severity, shown) do
    site_id = scope.site_id

    for resource <- Discovery.paper_trailed(),
        version = version_resource(resource),
        table = table_for(version),
        valid_ident?(table),
        module = to_string(resource),
        valid_module?(module),
        about?(scope, module),
        Helpers.shows?(shown, module) do
      user_col =
        if Ash.Resource.Info.attribute(version, :user_id), do: "user_id::text", else: "NULL::text"

      """
      (SELECT 'version' AS source, '#{module}' AS resource,
              version_action_name::text AS action,
              version_source_id::text AS source_id,
              NULL::text AS event_id,
              site_id::text AS site_id,
              #{user_col} AS user_id,
              version_inserted_at AS inserted_at,
              (COALESCE(changes, '{}'::jsonb) || COALESCE(version_action_inputs, '{}'::jsonb)) AS payload
         FROM #{table}
        WHERE TRUE#{version_site_clause(site_id, shares_globals?(resource))}#{content_severity_clause(severity, "version_action_name")}#{resource_clause("'#{module}'")}#{search_clause(["'#{module}'", "version_action_inputs::text", "COALESCE(changes->>'title', changes->>'name')"])}#{scope_clause(scope, record: "version_source_id", at: "version_inserted_at")}
        ORDER BY version_inserted_at DESC
        LIMIT $1)\
      """
    end
  end

  defp event_branches(_scope, "error", _shown), do: []

  defp event_branches(%{recipient: recipient}, _severity, _shown) when is_binary(recipient),
    do: []

  # An event log that keeps its site in a `site_id` uuid column is read through it (an index); one
  # that keeps it only inside its JSONB is read there. One whose `record_id` is a uuid is narrowed
  # to a record by that column, any other by its text.
  defp event_branches(scope, severity, shown) do
    site_id = scope.site_id

    claimed = UnionSource.event_logs()

    for resource <- Discovery.event_logs(),
        resource not in claimed,
        table = table_for(resource),
        valid_ident?(table) do
      {site_expr, site_clause} = event_site(resource, site_id)
      record = event_record(resource)

      """
      (SELECT 'event' AS source, resource::text AS resource,
              action::text AS action,
              record_id::text AS source_id,
              id::text AS event_id,
              #{site_expr} AS site_id,
              actor_id::text AS user_id,
              occurred_at AS inserted_at,
              (COALESCE(metadata, '{}'::jsonb) || COALESCE(data, '{}'::jsonb)) AS payload
         FROM #{table}
        WHERE TRUE#{site_clause}#{content_severity_clause(severity, "action")}#{resource_clause("resource::text")}#{shown_clause("resource::text", shown)}#{search_clause(["resource::text", "data::text", "COALESCE(metadata->>'title', metadata->>'name')"])}#{about_resource_clause(scope, "resource::text")}#{scope_clause(scope, [{:at, "occurred_at"}, record])}
        ORDER BY occurred_at DESC
        LIMIT $1)\
      """
    end
  end

  defp event_site(resource, site_id) do
    case Ash.Resource.Info.attribute(resource, :site_id) do
      %{type: type} when type in [Ash.Type.UUID, Ash.Type.UUIDv7] ->
        {"site_id::text", version_site_clause(site_id, false)}

      _jsonb ->
        expr = "COALESCE(metadata->>'site_id', data->>'site_id')"
        {expr, site_text_clause(site_id, expr)}
    end
  end

  defp event_record(resource) do
    case Ash.Resource.Info.attribute(resource, :record_id) do
      %{type: type} when type in [Ash.Type.UUID, Ash.Type.UUIDv7] -> {:record, "record_id"}
      _other -> {:record_text, "record_id::text"}
    end
  end

  # Runtime drafts (Page/Layout/ErrorPage) have no version/event/oban trail, so query each draft
  # table directly — one branch per table. One row = one draft's latest state, which is either
  # published (`status='published'`) or not.
  #
  # A discard is NOT reportable from here. These three resources do not archive — `destroy :destroy`
  # is a plain destroy — so discarding a draft removes the row and there is nothing left to select.
  # Only the live PubSub feed sees it, at the moment it happens
  # (`MishkaCmsCore.Activity.Sources.RuntimeDraft.handle_broadcast/1`).
  #
  # An earlier version DID soft-delete, and this branch read `archived_at` to spot it. When the
  # column went, every one of these branches started failing — and because `run/6` answers a failed
  # query with an empty list, that emptied the WHOLE log, silently, every branch, not just drafts.
  # Skipped for both severities a draft can no longer reach. `@warn_actions` is the destroy family,
  # and with the destroy arm gone this branch emits only 'publish' or 'update' — so a `warn` read
  # would scan all three draft tables to return nothing, every time. Same shape as
  # `version_branches/2`'s `"error"` skip.
  defp draft_branches(_scope, severity, _shown) when severity in ["warn", "error"], do: []

  defp draft_branches(%{recipient: recipient}, _severity, _shown) when is_binary(recipient),
    do: []

  defp draft_branches(scope, severity, shown) do
    site_id = scope.site_id
    action_expr = "(CASE WHEN status = 'published' THEN 'publish' ELSE 'update' END)"

    @draft_tables
    |> Enum.filter(&(Helpers.shows?(shown, &1.module) and about?(scope, &1.module)))
    |> Enum.map(fn cfg ->
      """
      (SELECT 'draft' AS source, '#{cfg.module}' AS resource,
              #{action_expr} AS action,
              id::text AS source_id,
              NULL::text AS event_id,
              site_id::text AS site_id,
              NULL::text AS user_id,
              updated_at AS inserted_at,
              jsonb_build_object('name', name, 'path', path) AS payload
         FROM #{cfg.table}
        WHERE TRUE#{version_site_clause(site_id, cfg.shared?)}#{content_severity_clause(severity, action_expr)}#{resource_clause("'#{cfg.module}'")}#{search_clause(["name", "path"])}#{scope_clause(scope, record: "id", at: "updated_at")}
        ORDER BY updated_at DESC
        LIMIT $1)\
      """
    end)
  end

  defp oban_branches(scope, severity, shown) do
    site_id = scope.site_id
    site_expr = "COALESCE(args->>'site_id', args#>>'{data,site_id}')"
    at_expr = "COALESCE(completed_at, discarded_at, inserted_at)"

    # WHO CAUSED THE JOB. `SendToOban` stamps the acting user onto the args — the same actor the
    # PaperTrail version of that very save records — so a failed compile names the person whose edit
    # caused it instead of answering "System". A job nobody triggered (a cron, a boot) has no
    # `actor_id` and correctly stays System.
    actor_expr = "args->>'actor_id'"

    [
      """
      (SELECT 'job' AS source, worker::text AS resource,
              (CASE WHEN #{@skipped_job} THEN 'skipped' ELSE state::text END) AS action,
              id::text AS source_id,
              id::text AS event_id,
              #{site_expr} AS site_id,
              #{actor_expr} AS user_id,
              COALESCE(completed_at, discarded_at, inserted_at) AS inserted_at,
              (CASE WHEN #{@skipped_job}
                    THEN args || jsonb_build_object('#{Oban.skip_key()}', meta->'skipped')
                    ELSE args END) AS payload
         FROM #{@oban_table}
        WHERE #{oban_states(severity)}#{owner_clause(scope)}#{finished_clause(scope)}#{site_text_clause(site_id, site_expr)}#{resource_clause("('Elixir.' || (args->>'resource'))")}#{shown_clause("('Elixir.' || (args->>'resource'))", shown)}#{search_clause(["worker::text", "args::text"])}#{scope_clause(scope, at: at_expr)}
        ORDER BY #{at_expr} DESC
        LIMIT $1)\
      """
    ]
  end

  # The emails the CMS sent: a row about a record is filed under the record's resource, one about
  # nothing under the mail log's own, so the viewers of that area see it (`shown_clause/2`). Its
  # severity is how it went: sent or sending is info, no provider a warning, failed an error.
  defp mail_branches(scope, severity, shown) do
    resource = "COALESCE(about_resource, '#{@mail_resource}')"

    [
      """
      (SELECT 'mail' AS source, #{resource} AS resource,
              status::text AS action,
              COALESCE(about_id, id)::text AS source_id,
              id::text AS event_id,
              site_id::text AS site_id,
              user_id::text AS user_id,
              inserted_at AS inserted_at,
              jsonb_build_object('purpose', purpose, 'recipient', recipient, 'subject', subject,
                'status', status, 'provider', provider, 'message_id', message_id, 'error', error,
                'attempts', attempts, 'updated_at', updated_at, 'about_resource', about_resource,
                'about_id', about_id) AS payload
         FROM #{@mail_table}
        WHERE TRUE#{version_site_clause(scope.site_id, false)}#{mail_severity_clause(severity)}#{resource_clause(resource)}#{shown_clause(resource, shown)}#{search_clause(["recipient", "subject", "purpose"])}#{scope_clause(scope, record: "about_id", recipient: "recipient", at: "inserted_at")}
        ORDER BY inserted_at DESC
        LIMIT $1)\
      """
    ]
  end

  defp mail_severity_clause("info"), do: " AND status IN ('sent','queued')"
  defp mail_severity_clause("warn"), do: " AND status = 'not_configured'"
  defp mail_severity_clause("error"), do: " AND status = 'failed'"
  defp mail_severity_clause(_severity), do: ""

  # The `about_resource` hint: a version or draft table of another resource cannot hold the record.
  defp about?(%{about_id: nil}, _module), do: true
  defp about?(%{about_resource: nil}, _module), do: true
  defp about?(%{about_resource: resource}, module), do: resource == module

  defp about_resource_clause(%{about_id: id, about_resource: resource}, expr)
       when is_binary(id) and is_binary(resource),
       do: " AND #{expr} = '#{resource}'"

  defp about_resource_clause(_scope, _expr), do: ""

  defp run(%{sql: []}, _scope, _cap, _limit, _offset, _resource, _search), do: []

  # Params: $1 = cap, $2 = limit, $3 = offset, $4 = resource (or nil), $5 = search
  # (or nil), then the scope's own (`scope/1`: the tenant's site first), then the union sources'.
  # sobelow_skip ["SQL.Query"]
  defp run(union, scope, cap, limit, offset, resource, search) do
    sql = """
    SELECT source, resource, action, source_id, event_id, site_id, user_id, inserted_at, payload
    FROM (
    #{Enum.join(union.sql, "\n  UNION ALL\n")}
    ) t
    ORDER BY inserted_at DESC NULLS LAST
    LIMIT $2 OFFSET $3
    """

    params = params([cap, limit, offset, resource, search], scope, union)

    case Ecto.Adapters.SQL.query(@repo, sql, params) do
      {:ok, %{columns: columns, rows: rows}} -> decode(columns, rows, union.sources)
      other -> log_failure("page", other, [])
    end
  end

  # An empty answer and a BROKEN answer look identical to every caller here, and the log page draws
  # both as "No matching events". That is how a dropped column went unnoticed: one branch referenced
  # `archived_at` after it was removed, the UNION failed, and the whole log read zero — every source,
  # silently, with nothing anywhere to say why.
  #
  # The empty return stays: a log page that renders is better than one that 500s, and these queries
  # are read-only. What changes is that the failure is now on the record.
  defp log_failure(what, reason, empty) do
    Logger.error("[Activity.Query] #{what} query failed, answering empty: #{inspect(reason)}")
    empty
  end

  defp decode(columns, rows, sources) do
    index = columns |> Enum.with_index() |> Map.new()
    installed = installed_for(rows, index)

    # `complete_entry/1` is the seam: a source writes whatever map it likes, and what leaves here is
    # always whole, so the widgets and the timeline can dot-access an entry without a KeyError.
    # Every entry also keeps the branch it came from and the row's payload, which the entry's
    # drawer lays out (`MishkaCmsCore.Activity.Helpers.facts/1`).
    Enum.map(rows, fn row ->
      %{"source" => source, "payload" => payload} = map = to_map(row, index)

      map
      |> dispatch(sources, installed)
      |> Helpers.complete_entry()
      |> Map.put_new(:source, source)
      |> Map.put_new(:payload, payload)
    end)
  end

  defp to_map(row, index), do: Map.new(index, fn {column, i} -> {column, Enum.at(row, i)} end)

  # A job's words come from every installed union source (`UnionSource.job_label/2`), not only the
  # ones that gave this read a branch, asked once for a page that holds a job.
  defp installed_for(rows, %{"source" => at}) do
    case Enum.any?(rows, &(Enum.at(&1, at) == "job")) do
      true -> UnionSource.all()
      false -> []
    end
  end

  defp installed_for(_rows, _index), do: []

  defp dispatch(%{"source" => "version"} = row, _sources, _installed),
    do: PaperTrail.entry_from_row(row)

  defp dispatch(%{"source" => "event"} = row, _sources, _installed),
    do: EventLog.entry_from_row(row)

  defp dispatch(%{"source" => "draft"} = row, _sources, _installed),
    do: RuntimeDraft.entry_from_row(row)

  defp dispatch(%{"source" => "job"} = row, _sources, installed),
    do: Oban.entry_from_row(row, installed)

  defp dispatch(%{"source" => "mail"} = row, _sources, _installed), do: Mail.entry_from_row(row)

  # A union source's row: the sources were asked once for this read, so every `source` value its
  # SQL can answer with is one of theirs.
  defp dispatch(%{"source" => source} = row, sources, _installed),
    do: Map.fetch!(sources, source).entry_from_row(row)

  # Tenant version scope. A tenant always sees its OWN site; it ALSO sees global
  # (site_id IS NULL) rows ONLY for resources that share their globals with tenants
  # (`shares_globals?/1`) — i.e. the runtime resources whose own admin page already
  # shows globals read-only (Component/Layout/JsHook/Stylesheet). It never sees
  # another tenant. Master (site_id nil) gets no clause and sees everything.
  #
  # `$6::text::uuid` (not `$6::uuid`): the inner `::text` forces Postgrex to send
  # $6 as text — the same type the event/oban jsonb branches compare against — so
  # one text param serves every branch; the outer `::uuid` makes the right side a
  # uuid constant, leaving the column un-cast so the index is usable.
  @doc """
  The tenant scope of a branch over a table with a `site_id` uuid column: nothing when every site
  is read (`site_id` is `nil`), else the tenant's own rows (`$6`), and the shared ones too when
  `shared?`. A clause builder for a union source's branch.
  """
  @spec version_site_clause(String.t() | nil, boolean()) :: String.t()
  def version_site_clause(nil, _shared?), do: ""

  def version_site_clause(_site_id, true),
    do: " AND (site_id = $6::text::uuid OR site_id IS NULL)"

  def version_site_clause(_site_id, false), do: " AND site_id = $6::text::uuid"

  # Events (per-extension logs) and Oban jobs are NOT globally shared with tenants,
  # so a tenant sees only its own site for those — never global.
  defp site_text_clause(nil, _expr), do: ""
  defp site_text_clause(_site_id, expr), do: " AND #{expr} = $6::text"

  @doc """
  The predicate a resource-scoped log narrows a branch by: `expr` (the SQL of the row's resource
  module name) equal to `$4`, or anything when no resource is asked for. A clause builder for a
  union source's branch.
  """
  @spec resource_clause(String.t()) :: String.t()
  def resource_clause(expr), do: " AND ($4::text IS NULL OR #{expr} = $4::text)"

  @doc """
  The predicate a search narrows a branch by: any of `exprs` (SQL text expressions) matching `$5`,
  or anything when nothing is searched for. A clause builder for a union source's branch.
  """
  @spec search_clause([String.t()]) :: String.t()
  def search_clause(exprs) do
    ors = Enum.map_join(exprs, " OR ", &"#{&1} ILIKE $5::text")
    " AND ($5::text IS NULL OR #{ors})"
  end

  @doc """
  `search_clause/1` that also keeps the rows whose action is one of `actions`: the read's
  `search_actions`, the actions whose sentence holds the words searched for
  (`MishkaCmsCore.Activity.Behaviours.UnionSource.search_actions/2`). `action_expr` is the SQL of the
  row's action. An action is written into the SQL only when it is a plain name (letters, digits and
  `_`), like a table name; the search itself stays the `$5` parameter.
  """
  @spec search_clause([String.t()], String.t(), [String.t()]) :: String.t()
  def search_clause(exprs, action_expr, actions) do
    case Enum.filter(actions, &valid_ident?/1) do
      [] ->
        search_clause(exprs)

      named ->
        listed = Enum.map_join(named, ", ", &"'#{&1}'")
        ors = Enum.map_join(exprs, " OR ", &"#{&1} ILIKE $5::text")
        " AND ($5::text IS NULL OR #{ors} OR #{action_expr} IN (#{listed}))"
    end
  end

  defp blank(value) when value in [nil, "", "all"], do: nil
  defp blank(value), do: to_string(value)

  defp like(value) when value in [nil, ""], do: nil

  defp like(value) when is_binary(value),
    do: "%" <> String.replace(value, ~r/[\\%_]/, fn ch -> "\\" <> ch end) <> "%"

  defp like(_), do: nil

  @doc """
  Grouped options for the resource/source `:select` filter — one `{extension_label,
  [{resource_label, module_string}]}` group per extension (so same-named resources
  in different extensions, e.g. Blog vs Document "Tag", stay distinct).
  Covers version parent modules, distinct event-log `resource` values and the resources each
  union source files its rows under (`MishkaCmsCore.Activity.Behaviours.UnionSource.resources/1`,
  with the label the source gives); the value is the module string the SQL filters on.
  """
  def resource_options do
    versions = Enum.map(Discovery.paper_trailed(), &to_string/1)

    events =
      (Discovery.event_logs() -- UnionSource.event_logs())
      |> Enum.map(&table_for/1)
      |> Enum.filter(&valid_ident?/1)
      |> Enum.flat_map(&distinct_event_resources/1)

    union =
      UnionSource.resources()
      |> Enum.filter(&valid_module?(elem(&1, 1)))
      |> Map.new(fn {label, module} -> {module, label} end)

    union = Map.put_new(union, @mail_resource, gettext_noop("Email"))

    (versions ++ events ++ Enum.map(@draft_tables, & &1.module) ++ Map.keys(union))
    |> Enum.uniq()
    |> Enum.group_by(&group_label_of/1, &{option_label(&1, union), &1})
    |> Enum.map(fn {group, opts} -> {group, Enum.sort_by(opts, &elem(&1, 0))} end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp option_label(module, union) do
    case Map.fetch(union, module) do
      {:ok, label} -> Helpers.translate(label)
      :error -> resource_label_of(module)
    end
  end

  defp group_label_of(resource_string) do
    resource_string
    |> String.split(".")
    |> Enum.at(1, gettext("Other"))
    |> String.replace(~r/([A-Z])/, " \\1")
    |> String.trim()
  end

  @doc ~s|Humanise a `"Elixir.A.B.Thing"` resource string to `"Thing"` (spaced).|
  def resource_label_of(resource_string) do
    resource_string
    |> String.split(".")
    |> List.last()
    |> String.replace(~r/([A-Z])/, " \\1")
    |> String.trim()
    |> Helpers.translate()
  end

  # sobelow_skip ["SQL.Query"]
  defp distinct_event_resources(table) do
    sql = "SELECT DISTINCT resource FROM #{table} WHERE resource IS NOT NULL"

    case Ecto.Adapters.SQL.query(@repo, sql, []) do
      {:ok, %{rows: rows}} -> Enum.map(rows, fn [r] -> r end)
      other -> log_failure("resources", other, [])
    end
  end

  @doc """
  Whether a resource shares its global (`site_id` nil) rows with tenants — true iff
  it exposes the `:for_tenant_with_globals` read, the same rule its own admin page
  uses (Component, Layout, JsHook, Stylesheet). Tenants see global activity only for
  these; everything else (Page, ErrorPage, Media, blog, document, …) stays
  own-site-only for tenants.
  """
  def shares_globals?(resource),
    do: !is_nil(Ash.Resource.Info.action(resource, :for_tenant_with_globals))

  @doc """
  The predicate a severity narrows a content branch by, over `column` (the SQL of the row's action):
  a `"warn"` read keeps the destroy family, an `"info"` read everything else, and any other value,
  `nil` included, keeps every row. A clause builder for a union source's branch.
  """
  @spec content_severity_clause(String.t() | nil, String.t()) :: String.t()
  def content_severity_clause("warn", column), do: " AND #{column} IN (#{@warn_actions})"
  def content_severity_clause("info", column), do: " AND #{column} NOT IN (#{@warn_actions})"
  # Catch-all (incl. nil) → no severity predicate. Total by construction, so a value
  # that slips past the normalize_filters whitelist can never raise here.
  def content_severity_clause(_severity, _column), do: ""

  # The jobs of each severity. A job an admin skipped carries `meta.skipped`: it is a Skipped row,
  # whether the skip cancelled it or it had already been given up on, and never an Error one.
  defp oban_states("info"), do: "state::text = 'completed'"
  defp oban_states("warn"), do: "state::text = 'retryable' AND NOT #{@skipped_job}"
  defp oban_states("error"), do: "state::text = 'discarded' AND NOT #{@skipped_job}"
  defp oban_states("skipped"), do: "state::text IN ('discarded','cancelled') AND #{@skipped_job}"
  # Catch-all (incl. nil) → all job states.
  defp oban_states(_severity),
    do:
      "(state::text IN ('completed','discarded','retryable') OR (state::text = 'cancelled' AND #{@skipped_job}))"

  # A log that hides the jobs that finished well keeps the failed, retrying and skipped ones.
  defp finished_clause(%{finished: :hide}), do: " AND state::text <> 'completed'"
  defp finished_clause(_scope), do: ""

  defp version_resource(resource), do: AshPaperTrail.Resource.Info.version_resource(resource)

  defp table_for(nil), do: nil
  defp table_for(resource), do: AshPostgres.DataLayer.Info.table(resource)

  defp valid_ident?(table) when is_binary(table), do: Regex.match?(~r/\A[a-zA-Z0-9_]+\z/, table)
  defp valid_ident?(_), do: false

  defp valid_module?(module), do: Regex.match?(~r/\A[a-zA-Z0-9_.]+\z/, module)
end
