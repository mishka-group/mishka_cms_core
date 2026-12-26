# Events

Every event of the core a plugin can hear is named here, with its payload, in the commit that fires it. The moduledoc of the module that
fires one has the whole contract, often with a small plugin.

How to read the tables:

- **told**: nothing is read back.
- **collects**: the payload has a list; add to it and answer the whole payload.
- **changes**: the answer takes the place of the payload.
- **asks**: the answer decides, and a plugin that cannot run or raises is a no, except where the row says otherwise.

`conn` is a `Plug.Conn`, and a plugin on such an event may answer it halted.

## Writes of a resource

Fired by `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook` for every resource that lists it, an extension's too. `meta` has the `actor`,
the `site_id` and the `origin` of the write. `<app>` of the core is `cms_core`.

| Event | When | Payload |
|---|---|---|
| `<app>:<resource>:after_<action>` | told, after the commit of every create, update and destroy; a master's twin has a name of its own, `after_master_<action>` | the record |
| `<app>:<resource>:after_save` | told, after every create and update, whatever the action | the record |
| `cms_core:page:before_create`, `cms_core:user:before_create` | asks, inside the action, a page a master makes for a site too (`meta.site_id`) | the changeset; refuse with `Ash.Changeset.add_error/2` |
| `cms_core:user:before_save` | asks, before an admin invites or changes an account | the changeset |
| `cms_core:page:query_read_any`, `cms_core:user:query_tenant_read` | changes, before that read | the `Ash.Query` |
| `cms_core:user:master_creation_refused` | told, when somebody who may not tried to make a master | `%{action, actor_id, email}` |
| `cms_core:media:after_replace`, `cms_core:media:after_purge` | told, after a file is replaced or its bytes are deleted | the media record |
| `cms_core:media:path_refused` | told, when a path left the folder of its site | `%{op, relative_path, site_id}` |

The `<resource>`s of the core are `page`, `page_draft`, `layout`, `layout_draft`, `error_page`, `error_page_draft`, `component`, `stylesheet`,
`js_hook`, `media`, `media_category`, `redirect`, `setting`, `site`, `translation`, `user`, `permission`, `user_permission` and
`notification`. An extension's action may add `PluginBeforeHook` and `PluginQueryHook` to get the same two names.

## Providers and plugins the core collects

| Event | When | Payload |
|---|---|---|
| `mail:providers`, `captcha:providers`, `auth:providers`, `media:providers` | collects the providers a site may pick; a provider's `use` adds itself | `%{providers: [module]}` |
| `activity:sources` | collects the sources of the Activity log | `%{providers: [module]}` |
| `dashboard:widgets` | collects the cards of the dashboard; a board of an extension names an event of its own | `%{widgets: [Widget]}` |
| `dashboard:page_parts` | collects tabs, facts, buttons and the like of an admin page | `%{page, kind, parts}` and what the page adds |
| `settings:register` | collects the settings | `%{definitions: [definition]}` |
| `settings:panels` | collects the tabs of the Settings page | `%{panels: [], current_user}` |
| `settings:save:check` | asks, after the core's own checks and before a setting is saved | see `MishkaCmsCore.Runtime.Resources.Actions.SiteSettings` |
| `account:security:cards` | collects the cards of a person's security page | `%{cards}` |
| `doctor:checks` | collects the checks of "check and repair" | see `MishkaCmsCore.Install.DoctorChecks` |
| `installer:seed` | collects the parts an install may run, and runs the chosen ones | see `MishkaCmsCore.Install.Seeds` |
| `installer:extension:install` | asks one extension to set itself up on a site; its report goes in `reports` | `%{key, ask, site_id, reports}` and the actor |
| `installer:languages:saved` | told, when the wizard saved the languages of a site | `%{site_id, languages}` |
| `sidebar:menus` | collects the entries of the menu | `%{items: [Item]}` |
| `sidebar:status`, `sidebar:status:card` | collects the lines of the status card; changes the card | see `MishkaCmsCore.Layouts.SidebarStatus` |
| `topbar:needs`, `topbar:items`, `topbar:bands`, `topbar:status` | collects what waits for a person, buttons, bands and lines of the top bar | the context with `needs`, `items`, `bands` or `lines` |
| `topbar:search` | collects the answers of the admin search | see `MishkaCmsCore.Layouts.TopbarSearch` |
| `topbar:sites`, `topbar:sites:search` | changes the sites the switcher shows | see `MishkaCmsCore.Layouts.SiteSwitcher` |
| `failure:skip:changed` | told, when a failure is skipped or brought back | see `MishkaCmsCore.Skip` |

## Agents

| Event | When | Payload |
|---|---|---|
| `agent:actions`, `agent:operations` | collects what an agent may run, and the writes a receipt is kept for | `%{actions: []}`, `%{operations: []}` |
| `agent:prechecks` | asks whether an action would certainly refuse a call | see `MishkaCmsCore.Agent.Prechecks` |
| `agent:secret_shapes` | collects the beginnings of keys that are hidden in a receipt | `%{leads: []}` |
| `agent:receipt:finished` | told, when a receipt has its last stage | `%{receipt, site_id, operation, trigger, node}` |

## Mail and notifications

| Event | When | Payload |
|---|---|---|
| `mail:deliver:before` | changes an email before its row is written; stop it with `{:reply, :halt, Map.put(data, :suppress, true)}` | `%{email, site_id, purpose}` |
| `mail:delivered`, `mail:failed`, `mail:not_configured` | told, when an email was taken, given up or had no provider | `%{delivery_id, site_id, purpose}` and more |
| `notify:before_deliver` | changes or stops a notification | `%{attrs, audience}` |

## Sign-in and accounts

| Event | When | Payload |
|---|---|---|
| `AuthController.Success.BeforeAuth`, `AuthController.Success.AfterAuthentication`, `AuthController.Success.BeforeRedirect`, `AuthController.Success.SignIn` | changes, along a sign-in | `conn` in a map or alone, see `MishkaCmsCoreWeb.AuthController` |
| `AuthController.Success.EmailConfirmed`, `AuthController.Success.PasswordReset`, `AuthController.Success.Requested`, `AuthController.Success.Refused` | changes, after an email link, a reset, a request for a link, or one that is refused | the same |
| `AuthController.Failure.BeforeFailure`, `AuthController.Failure.BeforeRedirect`, `AuthController.Failure.Closed`, `AuthController.Failure.InvalidCredentials`, `AuthController.Failure.Provider`, `AuthController.Failure.SpentLink`, `AuthController.Failure.UnconfirmedUser` | changes, along a sign-in that failed, by its reason | the same |
| `AuthController.SignOut.BeforeSignOut`, `AuthController.SignOut.BeforeRedirect` | changes, along a sign-out | the same |
| `auth:gate:check` | asks whether somebody may sign in, register or reset | see `MishkaCmsCore.Accounts.AuthGate` |
| `auth:gate:refused` | told, when the gate said no | `%{action, site_id, email}` |
| `auth:gate:signed_out` | told, when a closed sign-in ended a session | `%{site_id, user_id, email}` |
| `auth:account:confirmed` | told, when an email is confirmed | `%{user_id, site_id, by}` |
| `auth:account:signed_out` | told, once an account is signed out everywhere: a password changed, reset, set or removed, or sign-in closed to it | `%{user_id, site_id, reason}`, see `MishkaCmsCore.Accounts.SignedOut` |
| `auth:account:withheld` | changes the answer for an account that is not shown | see `MishkaCmsCore.Accounts.User` |
| `auth:email:held` | told, when an email was not sent because of its limit | `%{to, tenant}` |
| `auth:captcha:refused`, `auth:captcha:unavailable` | told, when a captcha failed or its service did not answer | `%{form, reason, detail, site_id}`; the second has no `reason` |
| `auth:request:rate_limited` | changes the answer of a request over a limit | `conn`; `meta` has the limit and the site |
| `auth:live:rate_limited` | changes the socket of a starter sign-in page over a limit | the socket; `meta` has the limit and `site_id` |
| `auth:second_factor:enabled`, `auth:second_factor:disabled`, `auth:recovery_codes:generated` | told, when two-step sign-in changes | the user and the site, see `MishkaCmsCore.Accounts.User` |
| `auth:second_factor:refused` | told, for a wrong code | `%{user_id, site_id, reason}` |
| `auth:recovery_code:used` | told, when a recovery code signed somebody in | `%{user_id, site_id, left}` |

## Requests

| Event | When | Payload |
|---|---|---|
| `web:request:before_site_resolve`, `web:request:after_site_resolve` | changes, round the search of the site by its host | `conn` |
| `web:request:site_unavailable`, `web:request:asset_unavailable`, `web:request:sitemap_unavailable`, `web:request:session_refused`, `web:request:master_sign_in_refused` | changes the answer that is about to be a refusal | `conn`; `meta` has the site and why |
| `web:request:before_permission_gate`, `web:request:permission_gate` | changes, round the check of an admin page's permission | `conn`; `meta` of the second has `authorized` |
| `web:request:before_response` | changes, before a page is sent | `conn` |
| `web:response:before_security_headers` | changes, before the security headers are written | `conn` |
| `web:request:redirected` | changes the answer of a redirect rule | the answer; `meta` has `site_id`, `path`, `query` |
| `web:request:admin_language_chosen` | changes, when a person picks the admin's language | `conn`; `meta` has the language |
| `web:request:visitor_signed_in` | hands a guest's things to the account they signed in to; a failure leaves them for the next request | see `MishkaCmsCore.Runtime.VisitorKey` |
| `web:live:site_unavailable` | changes the socket of a page whose site went off | the socket; `meta` has `site_id`, `path` |
| `api:request:before_tenant_resolve`, `api:request:after_tenant_resolve`, `api:request:before_cors`, `api:request:cors_headers` | changes, along a request of the JSON:API | `conn` |
| `api:request:site_unavailable`, `api:request:no_tenant_refused`, `api:request:token_refused` | changes the answer of a refused API request | `conn`; `meta` has the site and why |
| `AssetsController.Serve.BeforeServe`, `AssetsController.Serve.BeforeAssetLookup`, `AssetsController.Serve.AfterAssetLookup`, `AssetsController.Serve.BeforeResponse` | changes, along the answer of a site's CSS or JS | see `MishkaCmsCoreWeb.AssetsController` |
| `seo:robots:lines` | changes the rules of `robots.txt` | `%{site, lines}` |
| `seo:sitemap:urls` | changes the addresses of the sitemap | `%{site, pages, urls}` |

## A page of the site

| Event | When | Payload |
|---|---|---|
| `runtime:page:source` | changes: reads the rows a page shows, once | see `MishkaCmsCore.Runtime.PageSource` |
| `runtime:page:frame` | changes the frame: languages, bar, layout | see `MishkaCmsCore.Runtime.SiteLayout` |
| `runtime:page:seo` | changes the head: title, description, canonical, pictures, rich data | see `MishkaCmsCore.Runtime.Seo` |
| `runtime:page:head`, `runtime:page:head_origins` | changes the site's own code in the head; collects the origins it needs | see `MishkaCmsCore.Runtime.HeadCodes`; `%{site_id, origins: []}` |
| `runtime:page:records` | collects the kinds of record a page may show | `%{site_id, records: []}` |
| `runtime:page:moved` | asks where an address that no page has went; `nil` when nobody knows | `nil`; `meta` has the site, page, record, params, path and query |
| `runtime:page:preview_states` | changes the states an editor may preview | see `MishkaCmsCore.Runtime.PreviewStates` |
| `page:form:submitted` | changes: a visitor sent a form; answer `handled: true` when it was kept | `%{form, values, page, site_id, handled}` |
| `runtime:render:before_content_component` | changes a component inside a text before it is drawn | see `MishkaCmsCore.Runtime.ContentComponents` |
| `runtime:render:component_unavailable` | changes what is drawn in place of a component that is not there | empty HEEx; `meta` says which |
| `runtime:content:editor_blocks`, `runtime:content:editor_palette` | changes the blocks and components the text editor offers | the list; `meta` has `current_user` |
| `runtime:component:crashed` | told, when a component raised while it was drawn | `%{component_name, site, site_id, error_id, error, stacktrace}` |
| `runtime:document:editor_url` | changes: the address of an editor for a record; with no answer the admin shows no button | see `MishkaCmsCore.Runtime.Authoring.Section` |
| `runtime:translations:used_keys` | collects the runtime words that code reads, so "Remove unused" keeps them | `%{site_id, keys: []}` |
| `runtime:provision:snippets` | told to an editor: the snippets an extension brings to a site | see `MishkaCmsCore.Runtime.ExtensionProvision` |

## The runtime: compiling, starting and stopping a site

| Event | When | Payload |
|---|---|---|
| `runtime:before_compile`, `runtime:after_compile` | told, round one compile job | the metadata; `%{args, result}` |
| `runtime:compile:before_page`, `runtime:compile:after_page`, `runtime:compile:before_layout`, `runtime:compile:after_layout`, `runtime:compile:before_component`, `runtime:compile:after_component`, `runtime:compile:before_error_page`, `runtime:compile:after_error_page` | told, round the compile of one record | the parameters of the compile |
| `runtime:compile:before_module`, `runtime:compile:after_module`, `runtime:after_module_compile` | told, round one module; the last says a module of the site was replaced | `%{file}`; `%{module}` |
| `runtime:compile:cache_hit`, `runtime:compile:cache_miss` | told, when a kept module was used or not | `%{module, key}`; the second has `reason` |
| `runtime:compile:before_css`, `runtime:compile:before_js` | told, before a bundle is built | `%{site}` |
| `runtime:compile:css`, `runtime:compile:js`, `runtime:compile:lazy_js` | changes a built bundle | the text of it; `meta` has the site |
| `runtime:compile:js_hook_skipped` | told, when a JS hook was left out | `%{hook, site, reason}` |
| `runtime:compile:content_components` | collects components, icons and classes a text may use, for the site's CSS | `%{site, site_id, components, icons, classes}` |
| `runtime:compile:before_page_prefetch`, `runtime:compile:after_page_prefetch` | changes the components loaded ahead for a page; told what was built | `components`; `built`, `failed` |
| `runtime:compile:before_sitemap`, `runtime:compile:after_sitemap` | told, round a sitemap | `%{site}`; `%{site, urls, files}` |
| `runtime:compile:offline_page_failed` | told, when the offline page could not be made | `%{module, site, reason}` |
| `runtime:compile_gate:acquired`, `runtime:compile_gate:released` | told, when a compile gets or gives back its turn | `%{at}` |
| `runtime:before_bulk_sync`, `runtime:after_bulk_sync` | told, round a build of many records at once | `%{scope, kinds}` |
| `runtime:boot:before_compile_site`, `runtime:boot:after_compile_site` | told, round each site as the node starts | `%{site_id, site_name}` |
| `runtime:health:ready` | asks whether the node may take traffic | `:ok`; answer `{:error, reason}` to say no |
| `runtime:site:before_rebuild`, `runtime:site:after_rebuild` | told, when a site is turned on, renamed or built again | `%{site_id, site_name, transition}` |
| `runtime:site:before_teardown`, `runtime:site:after_teardown` | told, round the removal of a site's modules | `%{site_id, site_name, modules}`; `counts` |
| `runtime:site:before_purge`, `runtime:site:after_purge` | told, round the deletion of all a site has | `%{site_name, remove_templates?}`; the result |
| `runtime:site:before_auth_pages`, `runtime:site:after_auth_pages` | told, round the writing of the sign-in pages | `%{site_id, site_name}`; the report |
| `runtime:site:manifest`, `runtime:site:after_icons` | changes the web manifest; told when the icons were drawn | `%{site, manifest}`; `%{site_id, hash, files}` |
| `runtime:ui_kit:before_install`, `runtime:ui_kit:after_install`, `runtime:ui_kit:before_uninstall`, `runtime:ui_kit:after_uninstall` | told, round a UI kit | `%{bundle_path, site_id}` before; the kit and `site_id` after |
| `runtime:share_card:targets`, `runtime:share_card:swept` | changes the records that get a share card; told which files were removed | see `MishkaCmsCore.Runtime.ShareCard`; `%{site_id, removed}` |
| `runtime:state:site:changed`, `runtime:state:site:availability_changed`, `runtime:state:assets:changed`, `runtime:state:metadata:changed`, `runtime:state:redirect:changed`, `runtime:state:sidebar:changed`, `runtime:state:viewer:changed` | told, when a cache of this node changed | `%{op, key}`, or `%{key}` alone |
| `runtime:state:language_group:changed` | told, when the original of a group of translations is deleted or archived | `%{op, key, resource, site_id, translations}` |
| `runtime:language:delete_refused` | told, when a record was kept because others are its translations | `%{resource, id, site_id, language, translations, message}` |
| `runtime:tenant:cross_site_refused` | told, when a write named a record of another site | `%{resource, field, id, tenant, actor_id}` |

## The visual editor

These names live in `MishkaCmsCore.Builder.Events`, whose moduledoc explains each. The core fires `builder:attr:choices`,
`builder:component:notes` and `page:form:submitted` itself; the others are fired only where `mishka_cms_builder` is installed.

**They collect**: the payload has the list.

| Event | Payload | Fired from |
|---|---|---|
| `builder:components` | `%{entries: [PaletteEntry]}` | the Components palette |
| `builder:blocks` | `%{blocks: [Block]}` | the Blocks palette |
| `builder:elements` | `%{elements: [Element]}` | the Elements palette |
| `builder:inspector:sections` | `%{sections: [Section]}` | the Inspector |
| `builder:rails` | `%{tabs: [Tab]}` | the right-hand rail |
| `builder:studio:tabs` | `%{tabs: [Tab]}` | Studio |
| `builder:canvas:toolbar` | `%{actions: [Action]}` | the canvas toolbar — pressed, it announces `builder:canvas:toolbar:invoked` |
| `builder:commands` | `%{commands: [Command]}` | the command palette |
| `builder:audit:checks` | `%{checks: [Check]}`; for an editor kind also `editor`, `document` and `ctx` (`audit_checks/2`) | the Audit rail |
| `builder:audit:fixes` | `%{fixes: [Descriptor]}` | the Fix buttons of the Audit's rows — each a `kind: :audit_fix` descriptor that adds a fix to the findings of the rules its `config.rules` names, such as "Fix with AI" on any row |
| `builder:audit:insights` | `%{panels: [Descriptor]}` | the cards over the Audit's findings — each a `kind: :audit_insight` descriptor whose `render` draws an analysis; no card is drawn when nobody adds one |
| `builder:page_starters` | `%{structures: [Starter]}` | the empty-page picker |
| `builder:icon:libraries` | `%{libraries: [Library]}` | the icon picker |
| `builder:interactions` | `%{actions: [Action]}` | the Interactions section — see `MishkaCmsCore.Builder.Action` |
| `builder:conditions` | `%{rules: [Rule]}` | the Show-when section, whose rules write the element's `:if={…}` |
| `builder:js_hooks` | `%{hooks: [Hook]}` | the hook picker |
| `builder:mention:sources` | `%{sources: [Source]}` | @-mentions in review notes |
| `builder:kinds` | `%{kinds: [module]}` | the editors the builder opens besides the page editor — each a `use MishkaCmsCore.Builder.Kind` module, read with `MishkaCmsCore.Builder.Kind.all/0` |
| `builder:canvases` | `%{canvases: [Descriptor]}` | the canvas types an editor kind's `canvas` names — each a `kind: :canvas` descriptor whose `key` is the name and whose `run` is the module that draws and edits that canvas; the builder seeds its own |
| `builder:views` | `%{views: [Descriptor]}` | an editor kind's view switch — each a `kind: :view` descriptor drawn beside the kind's own views (Canvas, Outline, Code), its `render` drawing it in place of the canvas |
| `builder:sheet:tabs` | `%{tabs: [Descriptor]}` | the tabs of an editor kind's History sheet — each a `kind: :sheet_tab` descriptor beside the builder's History tab, its `render` the tab's body (a kind's named drafts and versions arrive here) |
| `builder:context:actions` | `%{actions: [Descriptor]}` | the menu a right press opens on a card, an edge, the bare canvas or a row of the Layers tree of an editor kind — each a `kind: :context_action` descriptor whose `run` is called with the target; the builder seeds its own items |

**They change or refuse**: the value itself, and the answer is honoured.

| Event | Payload |
|---|---|
| `builder:node:before_<op>` | `%{op, meta, error}`, `op` the validated `Op` and `meta` `%{token, section, resource_id, site_id, actor_id}` |
| `builder:serialize` | `%{heex, meta}`, `heex` the serialized HEEx string and `meta` `%{section, stage}` |
| `builder:history:query` | `%{query, source_type, source_id, branch_id}` |
| `builder:containment` | `%{allowed?, reason, parent, child, tree, components}` |
| `builder:preview:document` | a page: `%{html, resource, record_id, site_id, note}`; an editor kind: see `before_preview/1` |
| `builder:examples` | `%{examples, entry, site_id}` |
| `builder:preset:choices` | `%{choices, site_id}` |
| `builder:token:before_set` | `%{key, value, site_id, site_name, actor_id, error}` |
| `builder:ai:before_ask` | `%{prompt, scope, backend, section, resource_id, site_id, actor_id, error}` |
| `builder:form:role` | `%{role, entry}` |
| `builder:component:notes` | `%{notes, component, attrs, node_id, site_id, site_name}` |
| `builder:attr:choices` | `%{choices, source, component, attr, site_id, site_name}` |
| `page:form:submitted` | `%{form, values, page, site_id, handled}` |

**Gates**: `{:error, message}` in `error` refuses, and the editor says so.

| Event | Payload |
|---|---|
| `builder:save:before` / `builder:publish:before` | a page: `%{tree, serialized, resource_id, section, error}`; a kind: `%{document, resource_id, section, site_id, actor_id, error}` |
| `builder:draft:before_save` | a page: `%{section, resource_id, draft_id, label, serialized, site_id, actor_id, error}`; a kind: the same with `document` in place of `serialized` |
| `builder:review:before_comment` | `%{body, type, section, node_id, parent_comment_id, error}` |
| `builder:code:before_apply` | `%{source, tab, node_id, section, resource_id, site_id, actor_id, error}`; for a kind `tab` is `:document` (the Code view) or `:part` (the code drawer, `node_id` the part's id) |
| `builder:class:before_save` | `%{name, utilities, site_id, actor_id, error}` |
| `builder:element_css:before_save` | `%{node_id, css, owner, site_id, actor_id, error}` |

**They tell**: nothing waits on them.

| Event | Payload |
|---|---|
| `builder:session:after_open` / `after_close` | `%{token, section, resource_id, site_id, actor_id}` |
| `builder:node:after_<op>` | `%{token, section, resource_id, site_id, actor_id, kind, node_id, op}`; each op of a run also carries `run: %{ref, label}` |
| `builder:save:after` / `builder:publish:after` | `%{record_id, section, stage}` |
| `builder:draft:after_save` | `%{section, resource_id, draft_id, label, serialized, site_id, actor_id}`; a kind: `document` in place of `serialized` |
| `builder:review:after_comment` | `%{id, body, type, node_id, reply?, section, source_id, site_id, actor_id}` |
| `builder:element_css:after_save` | `%{node_id, css, owner, site_id, actor_id, stage}` |
| `builder:canvas:toolbar:invoked` | `%{action, node_id, token}` |
| `builder:form:after_rename` | `%{node_id, from, to, token, change, submit, section, resource_id, site_id, actor_id}` |
| `builder:form:after_customize` | `%{node_id, event, kind, section, resource_id, site_id, actor_id}` |
| `builder:form:after_create` | `%{node_id, seed, token, how, section, resource_id, site_id, actor_id}` |
| `builder:form:after_setting` | `%{node_id, seed, setting, value, section, resource_id, site_id, actor_id}` |
| `builder:hold:after_change` | `%{section, resource_id, site_id, holder_id, previous_id, reason}`, `reason` one of `:claimed`, `:handed`, `:expired`, `:released` |

## Events the core hears

Fired elsewhere, and heard by a plugin of the core: `RootHtml.MetaTags` (the host's root layout, for the icons of the admin) and
`knowledge:sources` (mishka_automation, for the pages of a site as a source).
