# Write a plugin

For who adds something to Mishka CMS Core from another package. A plugin is
one or more modules in a package of its own. Each joins an extension at one name, and the other side is not changed: with the
package removed, nothing of it is left. How the core fires its own events: [events-and-plugins.md](events-and-plugins.md).

The kinds the core takes, each with a contract that has a whole example in its moduledoc:

| Kind | Contract | Event |
|---|---|---|
| a mail provider | `MishkaCmsCore.Mail.Provider` | `mail:providers` |
| a captcha | `MishkaCmsCore.Captcha.Provider` | `captcha:providers` |
| a media store | `MishkaCmsCore.Runtime.Media.Provider` | `media:providers` |
| a sign-in provider | `MishkaCmsCore.Accounts.SignInProvider` | `auth:providers` |
| a dashboard widget | `MishkaCmsCore.Dashboard.Widget` | `dashboard:widgets` |
| a part of an admin page | `MishkaCmsCoreWeb.Live.Admin.PageParts` | `dashboard:page_parts` |
| an activity source | `MishkaCmsCore.Activity.Behaviours.UnionSource` | `activity:sources` |
| actions and operations of an agent | `MishkaCmsCore.Agent.Actions`, `MishkaCmsCore.Agent.Operation` | `agent:actions`, `agent:operations` |
| a check of "check and repair" | `MishkaCmsCore.Install.DoctorChecks` | `doctor:checks` |
| something in the visual editor | `MishkaCmsCore.Builder.Events` | `builder:*` |

The core brings no plugin for an extension.

## A plugin of the core

1. Pick the event, the place or the kind it joins: `usage-rules/events.md` has every name.
2. Write the module. The contract checks it as it compiles.
3. Prove it with the test case of its kind where there is one (`MishkaCmsCore.Test.PagePartsCase`, `MishkaCmsCore.Test.AgentActionsCase`), else with
   `MishkaCmsCore.Test.Installer.register!/2`.
4. Let the application of the package supervise the module, as every mishka_installer plugin. That is the whole registration.

A provider names an `id` and a `label`, its settings and its callbacks. An extension that has plugin kinds of its own asks of every plugin the same things
(`mishka_commerce/lib/mishka_commerce/plugin/`); a new kind here follows them where it can:

| Option | What it is |
|---|---|
| `key:` | Its own name: the package, a dot and a word (`my_package.points`). It never changes: a site's switch is kept by it |
| `label:` | The name a page shows |
| `summary:` | One sentence on what it does |
| `plugin:` | The key of the plugin it is a part of, when several modules have one switch |
| `on_by_default:` | Whether a site that never touched the switch has it on |
| `priority:` | Where it comes among the plugins of its name, low first |
| `settings:` | The guarded_struct a site fills in on the plugin's page |
| `always_on:` | No site may turn it off: another part stands on it |
| `maker:` | Who made it |
| `mark:` | What it is drawn with: `image`, a path the site serves, before `icon` with its `colour` and `ink` |

The label and the summary are written as plain English texts and translated when drawn.

**Several modules, one plugin.** One module has the plugin's own `key`, with its `label`, `mark`, `maker` and `settings`. Every
other module has a key of its own and names the first with `plugin:`. They are one entry with one switch: off takes all of them away,
in that site alone.

## What a plugin is held to

- **It never acts for another site.** Every call, job and query carries the `site_id` it was given.
- **It never writes in a question.** That is asked before the change and may be refused by the next plugin. One that is late, raises
  or answers something else **refuses**.
- **It never counts on a notice to arrive.** It runs once, after commit, and is lost when the server stops. Queue a job in it
  when missing one matters, and make the job safe to run twice ([jobs-that-run-twice.md](jobs-that-run-twice.md)).
- **It never writes a person down.** No email, name, address or payload in a log, an error, telemetry or a job's arguments:
  carry ids and read the record again.
- **It never keeps a secret in the open**: it goes into `settings:`, is sealed, and no page shows it again.
- **It never calls a function without a `@doc`, or a resource with `authorize?: false`**, and listens to no Ash signal or internal
  hook of another package: they change with no word.
- One that raises or is slow never takes a page down with it. It is left out, or refuses where it was asked first, and is counted
  with the name of the error.

## What another package reads

`usage-rules.md` says in its first lines what the package keeps; `usage-rules/` has every event, setting and public function. The whole
small module to copy is in the moduledoc of each contract.

## A plugin for another extension

This is for the extensions: the core has no such call and names no extension. The dependency is optional: the package compiles and
runs without it. One module holds every call to it, says
`@compile {:no_warn_undefined, TheirModule}` and asks `Code.ensure_loaded?/1` first:

```elixir
defmodule MyExtension.Tagging do
  @compile {:no_warn_undefined, MishkaAutomation.API}

  def available?(site_id),
    do: Code.ensure_loaded?(MishkaAutomation.API) and MishkaAutomation.API.available?(site_id)
end
```

Where it is absent or off for a site, `available?/1` is false and nothing of it shows: no button, no tab, no dead link. A module
that `use`s one of its contracts is compiled only when the package is there.

### What an agent and a workflow can do with an extension

Every action of a domain becomes a tool of an agent and a step of a workflow, with the policies of the resource, by one module:

```elixir
defmodule MyExtension.Hooks.AgentActions do
  use MishkaCmsCore.Agent.Actions,
    domains: [MyExtension],
    prefix: "my_extension",
    group: "content"
end
```

The action `:restore` of `MyExtension.Record` is then the tool `my_extension:record:restore`. The core serves its own actions the same way
(`lib/mishka_cms_core/agent/core_actions.ex`). `skip:` keeps an action out, with its reason: a
`system_` action, one that writes a secret. `rules: [{Resource, :action, :person}]` keeps one for a person. A read runs at once; a change asks a person first until
the site sets it to run without asking.

A step type, a template, a check or a block of mishka_automation is a module of its contract and a hook that adds it to its
event:

```elixir
defmodule Steps do
  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MyPackage.Send]}}
end
```

Say the `effect` of a step truthfully: a person is asked, or the step held, by it. A text goes to a model only through a job the
extension names, comes back as a draft, and a person accepts it. The whole small example is
`mishka_automation/test/support/outside_shop/`, explained in `mishka_automation/docs/plugin-in-one-page.md`.
