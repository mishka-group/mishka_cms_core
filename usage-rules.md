# Mishka CMS Core usage rules

For who builds on Mishka CMS Core: a host, a plugin or an extension.

It is the engine of Mishka CMS. It keeps the sites, their pages, layouts, components, media, translations and settings, the accounts and
permissions, and it brings the admin dashboard, mail, notifications and the Activity log. The host gives it a repo, an endpoint and a
router; an extension joins through its web module and Mishka Installer events, and the core never names it.

## Rules

- Reach a record through the actions of its resource, with an `actor` and a `tenant` (the `site_id`). Never write its tables with Ecto, and
  never set a status yourself.
- A person of a site runs the plain actions and only on that site. A master, a user with no `site_id`, runs the `master_*` twins. Both
  need the permission of the area, `admin:<dashboard|api>:<area>`, such as `admin:dashboard:runtime:page`. `authorize?: false` is for
  the code of a job or a boot that names its site itself, never for a request.
- Ask `MishkaCmsCore.Accounts.Helper` who somebody is (`master_user?/1`, `admin?/2`, `full_admin?/2`); do not read the list of permissions
  yourself.
- Listen by the function that answers an event's name where there is one, such as `PluginHook.event_name/2`, and put the plugin in
  the supervision tree of your application: one that is not supervised never registers.
- A plugin that is handed a list adds to it and gives the whole payload back. One that refuses answers with an error in the shape the
  event names.
- A key of a provider is a `:secret` setting, read with `MishkaCmsCore.Settings.secret/2`. No page shows it again.
- Every address a person typed is fetched with `MishkaCmsCore.Runtime.SafeFetch`.
- Every word a person reads goes through `MishkaCmsCore.Gettext`, in English; the site translates it.
- A plugin's payload may hold personal data: keep it out of logs.
- Use the test kit (`MishkaCmsCore.Test.*`, `MishkaCmsCore.DataCase`, `MishkaCmsCore.ConnCase`) in your own suite; do not copy it.

## More

- [usage-rules/events.md](usage-rules/events.md): every event and what a plugin is handed.
- [usage-rules/settings.md](usage-rules/settings.md): the settings.
- [usage-rules/api.md](usage-rules/api.md): what the host starts, the shared modules, the test kit, routes.
