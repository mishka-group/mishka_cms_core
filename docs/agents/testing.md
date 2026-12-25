# Testing

`mix test` (the alias runs `ash.setup` first). The harness ships with the package, in `lib/mishka_cms_core/test/`, since every extension's
suite runs on it; a change there is a change of public API. What is only ours is in `test/support/`.

| Module | Gives |
|---|---|
| `MishkaCmsCore.Test.Boot` | `start!/1`, once in `test_helper.exs`: Oban's tables, the permission catalogue, the caches, the runtime, the endpoint, the wait for the plugins |
| `MishkaCmsCore.DataCase` | the sandbox; `unload_built_on_exit`, `forget_settings/2`, `serve_the_site`, `watch_queue_signals`, `errors_on` |
| `MishkaCmsCore.ConnCase` | a `conn` and `make_api_request/3` for the JSON:API |
| `MishkaCmsCore.Test.Factory` | `create_site!/1`, `create_user!`, `create_page!`, `create_media!`, `named_permission!/1`, `unique_email/1` and the rest |
| `MishkaCmsCore.Test.Admin` | `serve_localhost!`, `create_admin`, `narrow_conn`, `build_conn_for_host`, `log_in`, `flashes` |
| `MishkaCmsCore.Test.Installer` | `register!/3` a plugin for one test, `await/2`, `sweep!/1` |
| `MishkaCmsCore.Test.EventCannotRun` | `stub!/1`: an event whose plugins cannot run |
| `MishkaCmsCore.Test.PagePartsCase`, `MishkaCmsCore.Test.AgentActionsCase` | the contract of a plugin of that kind, in one `use` line |
| `JsAssets`, `KitBundles`, `Pictures`, `Text`, `VersionHelpers`, `ObanMigration` in the same folder | small helpers, each with its moduledoc |
| `test/support/` | the test router and endpoint (port 4106), `*_host_live.ex` pages that hold one component, `plugins/`, `FakeClock`, `PeerProbe`, stand-ins for sign-in providers, Gettext backends of a site, `SlowestFormatter` |

- Jobs are manual: drain them. No sleeps or retries.
- A tenant change is tested with two sites; a permission change with someone who lacks it.
- A plugin test registers a probe; one left in Mnesia is swept at boot by the test helper.
- CI runs its partitions each on its own database (`MIX_TEST_PARTITION`).
- `config/test.exs` sends email to the Swoosh test adapter and a captcha's service to `Req.Test`, and runs `Isolated` inline. Bcrypt takes one round.
- A test tagged `:node` runs browser JavaScript in Node.js, and is left out where there is none. The JS hooks have their own tests:
  `bun run test` in `assets/`.

- Every control has a `data-testid`.
- When a page hangs, a job stalls or a test waits on a message that never comes, watch the running node
  before guessing: [insider.md](insider.md), or [recon.md](recon.md) for one question.

## Fast and reliable

Every test module follows these:

- **Async by default.** `use MishkaCmsCore.DataCase, async: true`, and every test makes its own sites (`create_site!/1` names them uniquely and drops them from `SiteState` when the test ends). A read of "all pages" filters to the test's own sites.
- **Processes reach the sandbox** through `$callers` (a `Task`) or `Ecto.Adapters.SQL.Sandbox.allow/3`, never through shared mode.
- **Global state only behind a tag**, in a small module that is not async and is tagged `:global_state`: application env, `:persistent_term`, stopping a supervised child, a plugin, the master site, a global record (`site_id: nil`).
- **Nothing an async test writes may be unique across tests.** A fixed name in a unique column (a permission's name, a site's host, a user's email) makes a second async test wait on the first one's whole transaction, and two such names taken in opposite orders deadlock. Factory defaults are unique on the node, and an email a test writes comes from `unique_email/1`. The permission catalogue (`Bootstrap.permissions/0`, plus any name the suite grants) is stored once by `Test.Boot` before the sandbox starts, so `named_permission!/1` only reads it; a test that counts permissions counts its own.
- **A site admin signs in on its own site's host** (`build_conn_for_host(site.host)`), not on a master `localhost` site: only a master needs the master site, and there is one per database, so a master's page stays sync.
- **Sites come from `create_site!/1`.** A site made through the action itself lands in `SiteState` and stays there after an async test. DDL in a test (`ALTER TABLE`, a rename) locks the table for every other test, and a setting written then read back goes through the cache's listener process: both stay sync.
- **No wall clock in an assertion.** Inject the clock or the limit as an option and assert on what the code decided.
- **No sleeps, retries or long timeouts** (`.claude/skills/mishka-code-design/references/testing.md`, "Waiting without timeouts"). A wait that really is long passes its own timeout, and the test's name says what it waits for.
- **Properties for rules, examples for named edge cases.** A rule checked by many look-alike examples becomes one StreamData property (`ExUnitProperties`) plus the few cases that have a name.
- **Watch the time.** CI prints the slowest modules and tests (`MishkaCmsCore.Test.SlowestFormatter`; `--slowest` runs one module at a time, so it is not used there). A module over about 3 s or a test over about 200 ms is a finding.

A browser run signs in once per role and keeps the session: signing in again and again trips the sign-in limiter, which lives in the
memory of the server, so a test copy that is locked is started again instead of waited for.

## A structure that helps build the feature

A feature comes with the test structure that helps build it (a kit in `lib/`, contract cases per plugin
kind, stand-ins for outside services, and `Igniter.Test` for every Igniter task), not only tests of its
output.

Tests here are not a check of one output after the fact. Each feature comes with the test structure
that makes it easy to build, change and prove: a test kit, contract cases, stand-ins and fixtures,
as Mishka Pay and Igniter do. This page is why, and the rules. How a test waits, stays async and is proved is in the
`mishka-code-design` skill, `references/testing.md`.

## Learn from

| Pattern | Where | What to copy |
|---|---|---|
| A test kit shipped in `lib/` for the package and for every project that uses it | `mishka_pay/lib/mishka_pay/test.ex` (`MishkaPay.Test`) | `setup!/0` in `test_helper.exs`; `start_plugin!/1`, `await_plugin!/1` (waits on mishka_installer's message, never sleeps); `put_keys/3`, `stub_http/1` per test process through `$callers`, so tests stay `async: true`; `sweep!/1` to clean what a killed run left |
| A contract case every plugin passes, ours and a project's | `mishka_pay/lib/mishka_pay/provider_case.ex` (`use MishkaPay.ProviderCase, provider: …`) | one `use` line runs the whole contract; each stage adds its operations' contract to the case |
| Stand-ins for outside services | `mishka_pay/lib/mishka_pay/__test/` (`MishkaPay.Test.PayPal`), `mishka_pay/test/support/stripe/stripe_mock.ex` | answer as the real service does, with no keys and no network; live tests run only when their key is set (tags excluded in `test_helper.exs`) |
| Test resources and plugins | `mishka_pay/test/support/` (`ash/`, `providers/`, `listeners/`, `gates/`, `credentials/`) | small real Ash resources and plugins made for tests, a `DataCase` with the SQL sandbox |
| Testing a mix task or installer | `mishka_pay/test/mix/tasks/mishka_pay.install_test.exs`, Igniter's `Igniter.Test` (https://igniter.hexdocs.pm/Igniter.Test.html) | `phx_test_project()` / `test_project()`, `assert_creates/2`, `assert_has_patch/3`, `assert_unchanged/1`; run twice, assert nothing changes; all `async: true`, no files written |

## Learn how Igniter built its own test framework, and build ours the same way

Igniter did not test its tasks by their output files. It made a test framework for itself,
`Igniter.Test` (source: `deps/igniter/lib/igniter/test.ex`, docs:
https://igniter.hexdocs.pm/Igniter.Test.html), and every Igniter task is tested with it. Read the
source before writing our kit. What it does, and what ours copies:

| Igniter.Test | What it gives | The shape for ours (`MishkaCmsCore.Test`) |
|---|---|---|
| `test_project(files: …)`, `phx_test_project()` | a whole project in memory, nothing on disk, `async: true` | one call that makes a site, its actors, its plugins and a few rows in the sandbox |
| every assertion takes the igniter and returns it | tests read as one pipe | create, publish, sync, assert each, in one pipe |
| `assert_creates`, `assert_has_patch`, `assert_moves`, `assert_rms`, `refute_creates`, `assert_unchanged` | assert on the effect, as a diff, not on the whole output | assert on rows, mail, jobs and events, not on a whole struct |
| `assert_has_notice`, `assert_has_warning`, `assert_has_issue`, `assert_has_task` | what the task told the user and queued | what the site was told, what was refused and why, which job was queued |
| `apply_igniter/1` | carry the result into the next step of the test | go on from the rows, as after a restart |
| `diff/1`, `puts_diff/1` | show what changed when a test fails | the story of a record as text, line by line |
| run twice, `assert_unchanged` | proves the task is idempotent | the same webhook twice makes one change |

Names to start from, as mishka_automation planned them. None is here yet; the shape is the rule for a new kit: an
in-memory world, pipeable assertions on effects, a text view for failures.

```elixir
test_world(sites: [:one], plugins: [MyPlugin])
|> run!(record)
|> assert_step(:fetch, :ok)
|> assert_notified(:owner)
|> assert_refused("reason")
|> assert_enqueued(:send)
```

`continue!/1` goes on from the rows, as after a restart, and `puts_journal/1` prints the record as text, step by step.

## The structure

```
lib/mishka_cms_core/test/boot.ex            what test_helper.exs starts, here and in every extension
lib/mishka_cms_core/test/data_case.ex       MishkaCmsCore.DataCase; conn_case.ex: MishkaCmsCore.ConnCase
lib/mishka_cms_core/test/factory.ex         create_<thing>!, through the resource's own action
lib/mishka_cms_core/test/<kind>_case.ex     the contract every plugin of one kind passes
lib/mishka_cms_core/test/<topic>.ex         verbs of one topic: plain functions
lib/mishka_cms_core/dev/generator.ex        MishkaCmsCore.Dev.Generator (Ash.Generator), one generator a resource
test/support/                               the test host and what only this suite needs
test/support/plugins/                       MishkaCmsCore.Test.Plugins.*: test plugins, swept at boot
test/mishka_cms_core/, test/mishka_cms_core_web/   one file per module or behaviour, on the paths of lib/
```

The kit lives in `lib/` so an extension tests the same way, since a dependency cannot reach another project's `test/support`. It compiles
outside the test environment. A test plugin is named `MishkaCmsCore.Test.Plugins.<Name>`, so `test_helper.exs` sweeps the ones a killed run left
registered. Rows a test starts from come from the factory, through the resource's own action; a test whose subject is
the action itself (its policy, its validation) calls the domain's code interface.

An extension boots the CMS in its own `test/test_helper.exs` as this suite does, with its plugins and the prefix of its own test plugins:

```elixir
:ok =
  MishkaCmsCore.Test.Boot.start!(
    otp_app: :my_extension,
    repo: MyExtension.Repo,
    endpoint: MyExtension.TestEndpoint,
    plugins: MishkaCmsCore.Application.plugins() ++ MyExtension.Application.plugins(),
    sweep: ["Elixir.MishkaCmsCore.Test.Plugins.", "Elixir.MyExtension.Test.Plugins."]
  )

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(MyExtension.Repo, :manual)
```

What it reads is `usage-rules/api.md`, "The test kit", and the moduledoc of each module.

## Rules

1. A feature lands with its test kit functions, contract case and stand-ins, not only its tests;
   the kit follows `Igniter.Test`'s shape (in-memory world, pipeable assertions on effects).
2. Wait on messages and telemetry (`assert_receive`), never `Process.sleep`, retries or a longer
   timeout.
3. `async: true` by default. A test is `async: false` only when it changes something every test sees
   (what it changes), and the reason is written at the top of the module.
4. No network: outside calls go through `Req.Test` stubs or a stand-in; live tests are tagged and
   excluded without their key.
5. Every new mix task and installer is tested with `Igniter.Test`, including that a second run changes
   nothing. The plain tasks that are here are tested by what they write (`test/mix/tasks/`).
6. The suite's setup (registry, repo, Oban, sweep) runs once in `test_helper.exs`, not per test.

7. A rule that must not touch the database proves it by counting the queries the test's own process made, from the repo's telemetry. How many rows came back is another question: a page that reads every row of a month into memory
   passes a query count, so a read that adds up has a bound on its rows too.
8. A row made with an actor is made as that person makes it, their permissions checked.
9. A new resource with a site has a test of two sites from its first commit.
10. Waiting for a page: a press or a filter answers before the table's own load does, so a helper waits until
    the page has no message and no async left, and answers the HTML. Never count renders. It waits for every page the test
    opened, as they share one database connection, and a read stopped inside a query ends that connection
    (`DBConnection.OwnershipError`).

## Which libraries are under test

CI tests against the **released** Mishka packages, a clone with siblings against the **unreleased** ones in the folders beside
it, so a green clone does not prove CI. What only a newer library has is asked for in one function, in the code and in the
test. A page offers nothing the library does not have.

## Speed

A site with a person in it costs some 18 ms and 28 queries, and the first use of an event in a run compiles it once, some 40 ms
(mishka_commerce). A test asks for the sites it needs and no more.

A slow test is a bug. Every task checks and fixes it:

- Run `mix test --slowest 10` on what the change touched; put the slowest list in the task report.
- A test over about 1 second, or a suite that got slower, is investigated before the commit: why
  (`async: false` without need, a sleep, a real HTTP call, a plugin started per test, a database
  set up per test, a large fixture, a compile in the test) and refactored to be fast.
- What made it slow, if it can come back, becomes a `FRICTION.md` row and then a check.
