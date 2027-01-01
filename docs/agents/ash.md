# The Ash ecosystem: what Mishka CMS Core uses, and why not yet

Four domains: `MishkaCmsCore.Runtime` (sites, pages, layouts, components, error pages and their drafts, stylesheets, JS hooks, head
code, media, redirects, translations, UI kits, settings), `MishkaCmsCore.Accounts` (users, permissions, tokens, identities,
recovery codes), `MishkaCmsCore.Notify` and `MishkaCmsCore.Mail`. The Activity log reads the versions of every domain the host lists.

- **Used**: AshPostgres, AshPaperTrail (one mixin a resource, in `resources/__mixins/`), AshArchival, AshAuthentication, AshJsonApi,
  AshRateLimiter, GuardedStruct and MishkaGervaz on the resources. **Not a dependency**: AshOban, AshStateMachine, AshEvents.
- **Policies** ask `MishkaCmsCore.Accounts.Checks.AccessPermissions` for a permission of the surface the request came by, then
  hold the row to the actor's site. `MishkaCmsCore.Runtime.Layout` is the one to read.
- **Jobs** are plain `Oban.Worker` modules in the `workers/` folder of their area, on the queues `default`, `notify`, `mail`,
  `media`, `share_cards`, `css_refresh` and `maintenance`. What this page says of AshOban is for an extension that uses it.

Hard rules 21 and 22. Read the newest docs before designing: hexdocs for each package at the
version in `mix.lock` (and the newest one), its CHANGELOG, and the Ash blog
(<https://ash-hq.org/blog>). The local copies are in `deps/<pkg>/documentation`.

These facts were read in the docs or found in our extensions (Ash 3.38.1 to 3.42.1, AshPostgres
2.16.0, AshOban 0.10.3; last read 2026-12-20). Check a fact again when you first rely on it.

## Migrations and snapshots

**Migrations and resource snapshots are made and changed only by `mix ash.codegen <name>`, never by hand**: no file in
`priv/repo/migrations/` or `priv/resource_snapshots/` is written, edited or deleted, a generated one that looks wrong
included. A migration written by hand drifts from its snapshot, and the next codegen then writes a wrong one. Change the
resource and run it again; when that cannot fix it, stop and ask the owner. Here both folders are only the suite's database,
and gitignored. They run with `mix ash.migrate` or `mix ash.setup`; `.claude/settings.json` refuses edits to them.

## Ash before anything of our own

Hard rules 4, 21 and 22 in full.

- **Ash for everything**: data, rules and work live in Ash resources and actions (validations,
  changes, preparations, policies, calculations, aggregates, AshOban triggers). No Ecto query, no
  context module and no business logic in a LiveView when Ash can say it.
- **The Ash ecosystem first, checked deeply in the newest docs**: before designing data, rules, reactions, history or
  jobs, read the newest docs of Ash and its extensions on hexdocs and the Ash blog (<https://ash-hq.org/blog>), where new
  features land first. Use what they offer before writing it; when it does not fit, write why in `docs/agents/ash.md`, with
  the date and the version. This repo is multi-tenant (`site_id`, attribute strategy), versioned (AshPaperTrail) and event-based, so the
  ecosystem's pieces for those come first: AshOban, AshPaperTrail, AshArchival, AshStateMachine, AshEvents. A resource that
  reacts to another resource's action does it by a signal, never by an `after_action` that calls the other domain; an
  extension extends us by mishka_installer events, never by our signals. "The state at a past time" and "a change that takes
  effect later" are a temporal resource first. Both, with their limits: `docs/agents/ash.md`.
- **Ash's newest features are re-checked at every Ash bump**: when `mix.lock` moves Ash or an
  Ash extension, read its CHANGELOG and the blog since the last version, and update
  `docs/agents/ash.md` with what we now use or why we do not yet.

## Always

- **Multi-tenant:** a resource of a site is a site row, `multitenancy do strategy :attribute; attribute
  :site_id; global? false end` (`global? true` where a global record is allowed), read and written only through Ash with the tenant.
- **Event-based:** every change is broadcast (`Ash.Notifier.PubSub`, the topics of `pub_sub`) and fires a
  mishka_installer event; a resource reacting to another's action is a signal (below).
- **Logged:** an extension with its own event log (AshEvents) shows every tracked resource in
  Activity with no wiring in the core. `mishka_document` has one to read.

## Signals (Ash 3.36+)

A resource that reacts to another resource's action listens to a signal: not an `after_action` that calls the other domain.
A notifier is only for at-most-once effects after commit (PubSub). Another extension extends us through mishka_installer
events, never our signals.

`deps/ash/documentation/topics/resources/signals.md`, `dsls/DSL-Ash.Signals.md`, and the blog
post <https://ash-hq.org/blog/introducing-signals/>.

- A signal module (`use Ash.Signals`, `signals do signal :name do argument … end end`) is the
  contract. The emitting action declares `emit Module, :name, fields: [...]`; the listening
  resource declares `signals_in do from Module do on :name, :action, opts end end`.
- Inline delivery (the default) runs the listener as a nested action in the emitter's
  transaction: a failing listener rolls the emitter back. `delivery: {AshOban.Signals, queue: …}`
  inserts a job in the same transaction that runs after commit and retries.
- Listeners run as the emitter's actor and tenant, so policies apply. Compile-time checks catch an
  unknown signal or field. `Ash.Signals.Test.assert_emits_signal/4` in tests.
- Fire and forget: when the caller needs a result back, call the other resource directly.
- An inline listener that refuses rolls the emitter back. A slow listener, or one that should hear
  later, uses the `AshOban.Signals` delivery; the emitter does not change.
- A listener's policy lets only the signal in, for the action and for the read that selects its records, so no person runs it
  by hand.
- **Not a signal:** a change that makes another row and needs its id back (a direct call), and a change that queues the record's
  own AshOban trigger.
- **The lock of the event log comes first:** an action AshEvents logs takes one lock for its whole site before it writes its row, and
  keeps it to the end. An action that locks other rows in a `before_action` waits for that lock before them (`EventLock.wait/2`
  of mishka_commerce).
- **What such an action decides, it decides about the row it locked:** put that row in as `data` of the changeset. A value equal to the
  one in `data` is dropped as no change, so with the row of an old page the write is lost and the answer is still yes.
- **Lock order:** when an inline listener locks rows of its own, write down one order for the whole
  chain. A listener that would lock the other way is delivered after commit.
- The `:ash_signals` compiler runs only in the top project: the CMS runs it for every extension. This repo has no signal yet;
  the first one adds that compiler to its `mix.exs` in the test env, where the suite is the top project.

## A `system_` action: who may run it, and how

An action whose name starts with `system_` is for a job, a webhook, a signal, or our own code acting for the site. Its
policy is `forbid_if always()`, so no person ever passes it. This repo has none yet; the first one brings a test that fails on one
without a policy (`mishka_commerce/test/mishka_commerce/authorizers_test.exs`).

- **A job or a signal** is let in by its own check, a `bypass` on `AshObanInteraction` or the signal's.
- **Code that is no job** runs it with `tenant:` and `authorize?: false`,
  and with no actor. That is allowed under all of these, and nowhere else:
  1. the call stands in a module of the area that owns the resource, never in a page, a controller, a plugin or another
     area;
  2. others reach it through a public function of that module whose `@doc` says who may call it and when;
  3. who asked was checked before, by the action or the door that led here;
  4. the `tenant:` is the site the caller names, or the `site_id` of a record our code read itself, never a value
     a browser or a plugin sent.
- **A read with `authorize?: false`** follows the same four, and gives a page only what its reader may see.

## Sites

The words are in `GLOSSARY.md`, the same as the host's.

- A record is **per site**: it carries `site_id`. Unique in one site: the name of a component, layout,
  page, error page, stylesheet, JS hook and media file, the path of a page and a layout, the `from_path` with its query of a redirect,
  the key and language of a translation, and the key of a setting. Unique in the whole installation: the name and host of a site, the
  email of a user, the name of a permission.
- A **master user** (no `site_id`) reads every site's rows through `master_*` actions, limited by its permissions;
  a full dashboard admin can do everything.
- A **site user** reads and writes only its own site's rows.
- A plugin, a job, an import, an export or an API call always acts with the acting user's site and permissions,
  never more.
- A site user who passes another site's tenant or names another site reads nothing.
- A **global record** (no `site_id`) is seen by every site next to its own rows and written only by a master user.
  Components, layouts, stylesheets, JS hooks, translations and settings may be global, and so are the users with no
  site, their notifications and emails. Pages, error pages, media, redirects and head code never are.
- A visitor runs a few actions with nobody signed in: sign-in, registration, a link by email, and the reads of the runtime. The
  limits of `MishkaCmsCore.Accounts.AuthRateLimit`, the captcha and `MishkaCmsCore.Accounts.AuthGate` stand before the first three,
  and the runtime serves only what the site has published.

Hard rule 25 in full. **Every site is isolated by `site_id`**: attribute multitenancy on a private `site_id`, and one policy rule per
permission area. A master reads all sites through `master_*` actions and changes one site; every form works for a
master (with a site choice) and for a site admin. A resource has its test of two sites from its first commit. A site's
keys are never used for another. A tenant narrows only what an action reads: a query from `data_layer_query` names
its site in the filter (`site_id == ^site_id`), and each such report has a test with two sites.
**What a visitor is not shown, no answer tells**: a filter, a sort, a relationship or a count gives a hidden value
away too, and Ash does not hold one that goes through a relationship to the field policies at its end. Before a
resource gets a `public_` or `my_` read, or is reached from one: `docs/agents/ash.md`, "What a visitor is not shown".

## What a visitor is not shown

Hard rule 25: no answer tells it.

A filter or a sort on a hidden field gives its
value away, and Ash does not hold one that goes through a relationship to the field policies at
its end. So on a resource with a `public_` or `my_` read, or reached from one: a field that is not
for everybody has a field policy, `filterable? false` and `sortable? false` (leaving it out of a
`select` hides nothing); a relationship to a resource with such fields is private, or has the same
two; a public aggregate counts only rows that person may read. A page of the admin's that filters
on such a field uses a private calculation with an argument. A test walks every resource, and names an exception there with its
reason (`mishka_commerce/test/mishka_commerce/visitor_leaks_test.exs`).

What one account holds, its site and its permissions, refuses a filter but answers the load that signs its holder in
(`MishkaCmsCore.Accounts.Checks.AccountWithheld`). The two are told apart by our own mark, set by a preparation: a load has
`context.accessing_from` before the preparations run. **No rule reads a key of Ash's `context.private`**: it is not promised, and
ash 3.43.2 took one away.

## AshOban triggers on site rows

A trigger's scheduler runs with no tenant (`list_tenants` defaults to `[nil]`), so on a
`global? false` resource it fails with "require a tenant". The way that works: the
trigger reads through a system-only read action (`multitenancy :allow_global`, keyset pagination) with `use_tenant_from_record? true`. It is one query over every
site per tick, and each job carries its row's site, so the worker's read and action run in that site.
The policy of that read lets only AshOban's private context pass. Not `list_tenants`: a function that
returns every site id is a query per site per tick, most of them empty, and one returning only sites with due rows is the same
query run twice (`deps/ash_oban/lib/transformers/define_schedulers.ex`, `AshOban.build_trigger/3`).

## Temporal resources (Ash, experimental)

The first choice for "the state at a past time" and "a change that takes effect later", before AshPaperTrail, AshEvents or
event sourcing.

`deps/ash/documentation/topics/advanced/temporal-resources.md`, the AshPostgres guide
`temporal-resources`, and <https://ash-hq.org/blog/introducing-temporal-resources/>.

- `temporal do strategy :context; attribute :valid_at end` on a resource whose period attribute
  is an `Ash.Type.Range` over `:utc_datetime_usec`. `as_of:` on reads, writes, loads, aggregates
  and calculations, passed like `tenant`; `now()` is anchored to it. A write `as_of` a future
  time schedules a change with no job.
- AshPaperTrail `mode :temporal_inline` keeps who changed what on the temporal rows.
- The blog's comparison: of paper trail, event-driven, event sourcing, AshEvents and temporal
  resources, only temporal resources answer "the state at a past time" in ordinary queries and
  take changes dated in the future, with the current state still in tables and ordinary app code.

**Requirements and limits:** AshPostgres on **PostgreSQL 18+** (`PRIMARY KEY (id, valid_at
WITHOUT OVERLAPS)`, `PERIOD` foreign keys with no `ON DELETE` / `ON UPDATE`), concurrent writes
retried up to 25 times then `AshPostgres.Temporal.WriteConflict`, one point in time per read,
custom changes and validations marked temporal-safe, manual actions not handled.

**Not here yet**: `min_pg_version/0` of `MishkaCmsCore.Repo`, and of the CMS, asks for PostgreSQL 16.9, so a site may run on a version
without them. CI runs on 18. Before the first temporal resource the owner raises that number. Mishka CMS Core uses none.

- A temporal read is one instant, never "all of history" (the guide's limits). A history a person pages
  through, compares and restores from keeps its own rows.
- Where they fit first: a membership (who held which role when, for an audit of a past decision), a setting changed ahead of
  time (a level or a budget from a date), and a row whose state a past record asks for.
- Every change, validation and preparation on a temporal resource declares `temporal_safe?/1`;
  `PERIOD` foreign keys take no `on_delete`, so cascades are written as Ash changes.

## Ash 3.42 (read 2026-12-15)

- **Keysets only on keyset pages** (`show_keysets_for_all_actions?` is false): a read page carries
  `__metadata__.keyset` on its rows only when the page was asked by keyset (`after`, `before`), or when
  the action is keyset-only. A page that needs "load older" asks by keyset from its first read. A read that offers both `offset?` and `keyset?` is read by limit or offset, and nothing
  reads its keyset.
- **Security fixes** (runtime filter checks, `update_many`, calculations that authorize, atomic
  bulk destroy): taken as they are; the tenant and policy tests of the suite run on them.
- **New, and worth a look before writing your own:** loading through aggregates (3.41), `Ash.Filter.reduce/3` (3.41), the
  `encrypted` and `hmac` types (3.41), `JSON.Encoder` for `Ash.CiString` and `Ash.Union` (3.42).

## Learned in a sibling extension

- A read over every site that loads aggregates or calculations needs `multitenancy :bypass_all`; plain `:bypass`
  leaves the nested ones without a tenant.
- A nullable reference with `match_with: [site_id: :site_id]` takes `match_type: :simple`; `:full` refuses the null.
- The other side of such a reference needs `identity :one_per_site, [:id]`, for the key `(site_id, id)`.
- Two resources over one table: the second has `migrate? false`, and its relationships `reference ..., ignore?: true`.
- An atomic update whose filter says "there is enough" is the check and the write in one. Read `records: []` as "no".
- A race is tested on connections of its own, and an answer that is neither yes nor the expected no
  fails the test: a deadlock looks like a refusal otherwise.

## Rate limits at the door

A counter that runs before any Ash action (an address, a key, a webhook) is
`MishkaCmsCore.Runtime.States.RateLimitState`. `ash_rate_limiter` limits one action per actor, and it
counts every run, not only the failures.

- **Count only the failures** of a sign-in or a key at the door, by address, and let a good key through from a slowed address. A
  limiter that hits on every run before the action would stop every honest caller, and would lock a good key out behind a
  shared address. The door also counts what never reaches an Ash action: no header, a malformed one, an unknown shape.
- **A refused open call may count two**, so probing runs out twice as fast.
- Keys of the extension's own are AshAuthentication's `api_key` strategy; never mount its `ApiKey.Plug`.

## Large tables, vectors and full text (Ash 3.42.1, AshPostgres 2.16.0, Postgres 18.7, pgvector 0.8.7 and 1.0.0)

Answered from running code in mishka_automation (2026-12-20); its Knowledge tables and their tests are the ones to read.

- **Hash partitions by site are generated.** `create_table_options "PARTITION BY HASH (site_id)"`
  and one `custom_statements` entry with a `DO` loop that makes the partitions; the generator
  writes the table, its indexes on the parent, then the statements, and Postgres puts every
  index on each partition. A `site_id` filter reads one partition.
- **The primary key is (`id`, `site_id`)**: Postgres requires every unique key of a partitioned
  table to hold the partition key, so the `site` belongs_to is `primary_key? true`. Ash then
  wants `site_id` before the tenant is written, so the create carries
  `MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant`.
- **The `site` key is `reference :site, ignore?: true`.** When the sites table comes later in
  the same migration (a test's one `setup` migration), the generator adds the foreign key as a
  later `modify`, and Postgres refuses to alter a partition key ("cannot alter column site_id
  because it is part of the partition key"). The rows go with a parent that has the site's key
  and cascades.
- **Identities hold, but AshPostgres cannot name a taken key or upsert.** Postgres reports a
  taken key under the partition's own index (`<table>_p3_site_id_heading_idx`), which
  `unique_index_names` (exact strings only) cannot match, so it is an unknown error; and every
  upsert returns `xmax`, which Postgres refuses on a partitioned table ("cannot retrieve a system
  column in this context"; `repo.include_upsert_action?/0` would turn it off for the whole host
  repo). So the system reads what is there first and inserts, updates and deletes what changed, never by upsert, and no
  person's input meets an identity there. Pin the taken key in a test, so an AshPostgres fix shows.
- **A `vector` column with no size** is `attribute :embedding, :vector` (no `dimensions`
  constraint). The repo needs `types:` with `AshPostgres.Extensions.Vector` (the host's `MishkaCms.PostgrexTypes`).
- **A partial `halfvec` HNSW index per size** is a `custom_indexes` entry:
  `index ["(embedding::halfvec(1024)) halfvec_cosine_ops"], using: "hnsw", where: "dimensions = 1024", all_tenants?: true`.
  A query uses it only when it names the same expression: `ORDER BY (embedding::halfvec(N)) <=>
  ($1::vector::halfvec(N))` with `dimensions = N`; the parameter goes through `::vector`, since
  Postgrex has no `halfvec` type. An Ash calculation of that fragment sends `embedding::vector::halfvec(N)`, which the index
  still matches. A filter by `exists(parent, ...)` and a tenant alone do not
  prune the partitions: name `site_id` in the filter, or Postgres probes all of them. At 10,000
  rows under a reader's filter the planner sorts exactly; it takes the index for a large site.
- **A weighted `tsvector` is a plain column the database keeps.** AshPostgres writes no
  generated column, so the generator writes `search tsvector` and its GIN index
  (`index [:search], using: "gin", all_tenants?: true`), and two custom statements add a
  `BEFORE INSERT OR UPDATE` trigger that weighs the heading `A` and the text `D` in the
  row's own config. A bulk create writes it too. Postgrex has no `tsquery` type either: a query
  passes text to `to_tsquery(config, ?)`, never a `?::tsquery` parameter.
- **A Postgres extension is installed through the host's repo**: the package declares
  `postgres_extensions: [...]` in its application env, and the
  host's `installed_extensions/0` is `BootHandler.postgres_extensions(["ash-functions", "citext"])`
  (mishka_cms_core). A server without it stops the migration with one sentence.

## Before we write our own

- **AshStateMachine** (0.3.1) for a record that moves between states. Its `state_machine` block is
  the one table of which action moves a record from which state to which; actions call
  `transition_state/1` (or `AshStateMachine.transition_state/2` in a change). Its
  refusal (`AshStateMachine.Errors.NoMatchingTransition`) is worded for a developer, so a page says it
  in its own translated sentence. `transition_state/1` checks the record as it was read
  unless the action is atomic, and an action with hooks is not. What makes such a move safe is
  `change filter(expr(state ...))`, which the database checks in the same `UPDATE`: every move of a record that two people or a
  job can move gets that filter, and a test that moves one read record twice. States that are data (steps a site or a
  plugin adds to) do not fit a fixed table.
- **AshArchival** (2.0.5): it turns every destroy into an archive (`archived_at`) and filters archived rows out of
  reads. Used here for the runtime resources. Decide per resource whether "archived" is a state
  the lists show, or a deleted row that is kept: where a destroy is the real delete and an archive is an update that keeps a
  reason and who, it would add `exclude_destroy_actions` and `exclude_read_actions` lists and remove nothing.
- **AshPaperTrail**: used here and in `mishka_blog` for versions. Where the event log is AshEvents, say
  why before adding both to one resource.

What was looked at and not used is written here, with the date and the version, so nobody looks twice.
