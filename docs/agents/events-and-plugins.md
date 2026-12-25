# Events and plugins: for an agent who fires one or adds a kind

How the core asks and tells plugins, and how a new event or kind is added. Every extension point is a `mishka_installer` event. The
payload of every event is in `usage-rules/events.md` and nowhere else. How a plugin itself is written:
[writing-a-plugin.md](writing-a-plugin.md).

| Part | What it does | Here |
|---|---|---|
| the names | an event is named where it is fired, as an attribute with a function beside it (`event/0`) that listeners read | the module of its area; the visual editor's are all in `MishkaCmsCore.Builder.Events` |
| the runner | runs the plugins of a name in their order | `MishkaInstaller.Event.Hook.call/3` |
| events of a write | fires them for every action of a resource, with no code in the action | `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook` after, `Changes.PluginBeforeHook` before, `Preparations.PluginQueryHook` on a read |
| providers | which plugins offer a job, and the one a site picked | `MishkaCmsCore.ProviderRegistry` |
| the places | draws the parts of a page, for who may see them | `MishkaCmsCoreWeb.Live.Admin.PageParts` |
| the core's own plugins | what the core adds to its own events | `MishkaCmsCore.Application.plugins/0` |

An extension with many kinds has a runner and a list of names of its own: `MishkaCommerce.PluginRun` and `MishkaCommerce.Events`.

## What is a plugin, and how an event is named

Hard rules 5 and 26 in full.

- **Plugin-based everywhere**: a provider (mail, captcha, media, sign-in), a setting, a menu entry, a widget, a part of an admin page, a
  check of "check and repair", an activity source, an agent's action is a plugin on a Mishka Installer event, and every
  place another package may want to extend fires an event. Mishka CMS Core stays small: it names no extension and holds no
  extension's feature.
- **Event names follow one rule**: `<area>:<thing>:<what>`, all lowercase. The areas are `runtime`, `auth`, `mail`, `api`, `web`,
  `topbar`, `sidebar`, `dashboard`, `settings`, `agent`, `installer`, `seo`, `builder` and the like; the events of a resource begin with
  its app, `cms_core`.
  - `before_<verb>` runs before the thing. Where the answer is read, the row in `usage-rules/events.md` says so.
  - `after_<verb>` or a past tense (`refused`, `changed`, `delivered`) tells what happened; nothing is read back.
  - A plural (`mail:providers`, `sidebar:menus`) collects: the payload has a list and each plugin adds to it.

  - An action and its `master_` twin fire one `before_` event, under the name of the action that is twinned
    (`{PluginBeforeHook, event: :create}` on `:master_create`): a rule a master slips past without a word is a fault.

  A point that may refuse says no when its plugins cannot run or raise: a failing plugin is never the same as no
  plugin. Every event a plugin can hear is named in `usage-rules/events.md` in the commit that fires it.

## The three ways to fire one

| You want | Write | When plugins fail |
|---|---|---|
| to tell | `Hook.call(name, payload, return: false)` | nothing waits; the work goes on |
| to collect or to let the value be changed | `Hook.call(name, payload)` and read the answer | the payload comes back as it was: right for a list or a look |
| to ask whether it may happen | `Hook.call(name, payload, cannot_run: refused, raised: refused)` | the answer is the refusal you gave |

- `Hook.call/3` answers the input unchanged when a plugin raises. For a gate that is a yes nobody gave, so a gate always
  gives `cannot_run:` and `raised:`. `auth:gate:check` and `MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook` are the ones to copy.
- **Tell after commit.** A notifier does; a call in an action goes in `after_transaction`.
- `meta:` is what a plugin may read and not change: the actor, the site, the origin of the write.
- Give the payload the record or its id, with the `site_id`, and never a secret, a visitor's text or an address.
- What comes back is another package's input: check it as you check a form's. A malformed entry is dropped and logged, and the rest
  still works.
- **A notice may be lost** when the server stops. What somebody waits for is a row first: [outside-calls.md](outside-calls.md).
- An event on a path every visit takes costs every visit: keep it out of a loop, and have a test that counts the queries.

## A new event is done when

1. its name stands once in the code, with a function that answers it when an extension listens on it;
2. the moduledoc of the module that fires it has a heading for it, with the payload and a small plugin;
3. a test fires it with a plugin that hears it or refuses it (`MishkaCmsCore.Test.Installer.register!/2`), and one that may refuse has a
   test with `MishkaCmsCore.Test.EventCannotRun`;
4. its row is in `usage-rules/events.md`; `agent_files_test.exs` fails until it is there.

A name that went out is not changed and a key of its payload is not taken away: extensions we do not know listen to it. When one must
go, the old one is fired beside the new one for a release, and the CHANGELOG says so.

## A new kind of provider is done when

1. it is a behaviour with a `use` that registers it, built on `MishkaCmsCore.ProviderRegistry`, with a whole example in its moduledoc
   (`MishkaCmsCore.Mail.Provider`);
2. a site picks one by a setting, and a site that picked none is told so and is never served by another site's;
3. its keys are `:secret` settings;
4. what the event cannot answer is a refusal, not "there is none".

## A new place on a page

One call of `PageParts` where it is drawn. A place with no part draws nothing. Its page key and kind go into the table of
`usage-rules/events.md` that `dashboard:page_parts` has.

## Traps already met

- A plugin left out of `MishkaCmsCore.Application.plugins/0` never registers; `application_test.exs` finds one.
- A plugin's exception holds its payload. Log what kind of failure and where, never its text.
- The compiled event is global to the node: a test that registers a plugin is `async: false`.
- Registrations are in Mnesia on disk: a run killed part-way leaves its plugin there, so `test_helper.exs` sweeps the test plugins.
