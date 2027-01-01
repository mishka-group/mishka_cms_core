# Settings: where a value lives, and a form two people have open

Read this before you add a switch, a number or a secret a site may change. How an extension does
it well: `mishka_commerce/lib/mishka_commerce/settings.ex` and `store/`.

The core owns the settings of the whole CMS. `MishkaCmsCore.Settings` reads them (from the cache of
`MishkaCmsCore.Runtime.States.SettingsState`), writes them (rows of `MishkaCmsCore.Runtime.Setting`) and collects what plugins declare on
`settings:register`. Every key of the core is in `usage-rules/settings.md`. They are shown on `/admin/dashboard/settings`, behind
`admin:dashboard:setting`; a definition may name other permissions for its own key.

A setting of the core itself is not declared by a hook: it is a line of `core_definitions` in `lib/mishka_cms_core/settings.ex`, or of the
module that owns it (a provider, a widget, the sign-in gate). The hook below is what an extension writes.

## Where a value lives

| It is | It lives in |
|---|---|
| a fact of the site that other rows or reads need | a column of one profile row a site |
| a switch or a number | a setting: defined on the event `settings:register` |
| a plugin's switch or its settings | a setting named after the plugin, through the one module that switches plugins |
| what only one plugin reads | the guarded_struct the plugin names, filled in on the plugin's page |
| a list a person keeps (a saved view, a set of rows) | a resource |

## A switch or a number

```elixir
defmodule MyExtension.Hooks.Settings do
  @moduledoc "The settings of My Extension."

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 60}
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def call(%{definitions: definitions} = data) do
    open =
      MishkaCmsCore.Settings.define("my_extension.open", :boolean,
        default: false,
        scope: :site,
        group: gettext_noop("My Extension"),
        permission: ["admin:dashboard:my_extension:settings"]
      )

    {:reply, %{data | definitions: definitions ++ [open]}}
  end
end
```

- The key begins with its area: `site.`, `security.`, `mailer.` in the core, the name of the package in an extension. Its type and its options are those
  of `MishkaCmsCore.Settings.define/3`; an `:integer` takes `min:`, `max:` and `unit:`. Its label is `gettext_noop/1`.
- It is read from a cache, with no query, and written through one function that checks the person's permission and the limits, and
  writes a line of what changed.
- While the database does not answer, a read keeps answering what was known. A cache of your own does the same: a read that failed is not "nothing is
  set" (`SettingsState`, "When the database does not answer").

## What every site has

A master on All sites sees each section of per-site settings as a list, one row a site, built from the definitions
(`Runtime.SettingsSites`, drawn by `Components.SiteRows`): a setting with `scope: :site` or `:both` is in it with nothing added. What
exists once for each site and is no setting is listed by its own page with the same component, never with "pick a site first".

- A row says the site's value and where it comes from: its own, every site's, the default, or held for every site (`resolve: :any`).
- Its Change is the address of the site's own form (`?tab=<tab>&site=<site id>`), its Reset the action a site's form uses. Nothing
  there writes the value for every site.
- A panel on `settings:panels` is handed `picked_site`, `nil` while a master looks at every site.

## What must stay true

- **A form two people may have open** holds the version it was opened with, and a save over a newer one is refused with what the
  other person changed (`form_templates/meanwhile.ex` of mishka_commerce).
- **A secret** is named by its struct, sealed as it is written and never sent back to a browser: the box says that one is kept.
  A page with such a form is `use Phoenix.LiveView, log: false`. How it is sealed: [outside-calls.md](outside-calls.md).
- **A list of every site says "Set" or "Not set" for a secret** (`Settings.sites_with_own/1`, `secret_set?/2`), and opens none.
- **What stops a site's work asks first and tells after**, and drops what the sidebar kept
  ([extension-wiring.md](extension-wiring.md), rule 6).
- **A setting that is a list** tells in the history what was added and what was taken off, and every logged action has a
  sentence a person reads.

## Traps

- A setting saved in an async test is not in the cache after: the cache reads the row back in a process of its own. A test fills
  the cache alone, or is `async: false` and clears the setting in `on_exit`: the sandbox does not roll the memory back.
- What a setting is, is known to the whole node: a test that defines one puts the old list back.
- `guarded_struct`'s `builder` makes atoms of the keys of a map field: a map whose keys are data is a `dynamic_field`.
- A tile worked out in a template from rows goes stale: give it an assign that changes.
