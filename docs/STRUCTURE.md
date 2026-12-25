# The map: our repos, and where a file goes

Two questions: **which repo** holds the thing, and **which folder** of this one. Read it before you add a file, a folder or a
dependency, and before you write something another repo may have already.

## The repos

All on `https://github.com/mishka-group/<name>`. To read one: a sibling checkout (`../<name>`) first, then `deps/<name>`, then GitHub.

| Repo | What it is for | Go there when |
|---|---|---|
| **The CMS** | | |
| `mishka_cms` | the Phoenix app that people run: config, installed extensions, demo image, the shared CI workflows | wiring an extension in, CI |
| `mishka_cms_core` | the engine: sites (tenants), accounts, permissions, settings, runtime pages and components, translations, mail, notifications, jobs | anything every extension needs; the reference for patterns |
| `mishka_cms_builder` | the visual editor of pages, layouts and components | the canvas, its panels, drag and drop |
| **Extensions of the CMS** | | |
| `mishka_blog` | posts, bloggers, comments, ratings, feeds | the reference for an extension |
| `mishka_document` | versioned docs in many languages, with reviews | the reference for an extension |
| `mishka_automation` | workflows, AI models and agents, MCP, channels, knowledge | anything with AI: other extensions ask it |
| `mishka_commerce` | the shop: products, stock, carts, orders | selling; still being built |
| `mishka_cms_migration` | brings a WordPress site into the CMS | imports from another system |
| `mishka_cms_auth_google`, `_github`, `_slack`, `_discord` | one sign-in provider each, as a plugin | the smallest real examples of a plugin |
| **Libraries, usable without the CMS** | | |
| `mishka_installer` | plugins, events and hooks | an extension point |
| `mishka_gervaz` | admin tables and forms as a DSL on Ash resources | a table, a form, a field type, an error a person sees |
| `guarded_struct` | structs with validation, sanitizing and nesting | the shape of an input, an option or an answer |
| `mishka_pay` | payments: Stripe, PayPal, more as plugins | any payment; the model for a package's `mix ci`, `AGENTS.md` and test kit |
| `mishka_slug` | slugs that keep the script of the language | an address made from a title |
| `mishka_chelekom` | UI components for Phoenix and LiveView | a component; also how we write Igniter tasks |

Private repos are not listed here, since this page may stand in a public one.

### Who depends on whom

```
guarded_struct
  ├─ mishka_installer ── mishka_pay
  ├─ mishka_slug
  └─ mishka_chelekom
mishka_gervaz

mishka_cms_core          uses installer, guarded_struct, gervaz, slug; so do most extensions
  ├─ mishka_cms_builder
  ├─ mishka_cms_auth_*
  └─ the extensions      blog, document, automation, migration; commerce also uses pay
        └─ mishka_cms    the host; ships with the builder, blog, document and the sign-ins
```

A dependency points up in this tree, never down: the core knows no extension, and a library knows no CMS. What two extensions
share goes into the core or a library. One extension reaches another as an optional dependency only: through its events, or with
modules that are compiled only when the other one is there. Such optional ones today: automation knows the builder, migration the blog.

## This project

```
mishka_cms_core/
├── AGENTS.md                    the rules, read first; CLAUDE.md, GEMINI.md, .cursorrules only point to it
├── README.md                    what a person gets, how a host sets it up
├── GLOSSARY.md                  one word for one idea
├── FRICTION.md  TODO.md         what an agent had to guess; the known gaps
├── CHANGELOG.md  SECURITY.md
├── usage-rules.md, usage-rules/ for who builds on this package; ships with it
├── dependency-rules.md          where the rules of the dependencies are
├── mix.exs                      siblings through mishka_dep/2; the `ci` alias
│
├── lib/
│   ├── mishka_cms_core/                 what it does, one folder an area; `<area>.ex` beside it is its domain or front door
│   │   ├── application.ex       starts PubSub and the core's own plugins, listed in plugins/0
│   │   ├── supervision.ex       the processes the host starts, in three phases
│   │   ├── runtime.ex, runtime/ the domain of the sites; its folders are below
│   │   ├── accounts.ex, accounts/  users, permissions, sign-in, two-step, the gate and the limits
│   │   ├── settings.ex          reading, writing and declaring settings
│   │   ├── activity/            the log: its sources, entries and queries
│   │   ├── agent/               actions, operations, checks and receipts of an agent
│   │   ├── builder/             the contracts and event names of the visual editor, not the editor
│   │   ├── captcha/  mail/      the provider contract and the providers that ship
│   │   ├── notify/              notifications, their audience and delivery
│   │   ├── dashboard/           the board, the widget contract and the core's widgets
│   │   ├── sidebar/  layouts/   the menu, the top bar and the admin's frame
│   │   ├── install/             the installer's parts, seeds, extensions of a site, "check and repair"
│   │   ├── language_editions/  gettext/   editions of a record in several languages; the messages
│   │   ├── ui_kit/              the contract of a kit bundle
│   │   ├── skip/                skipping a failure
│   │   ├── test/                the test kit every extension uses: Boot, Factory, DataCase, ConnCase
│   │   ├── dev/                 generators and seeds
│   │   ├── repo.ex              only the repo of this package's own suite
│   │   └── *.ex                 shared helpers: provider_registry, extension_router, extension_live_view, localized, plain_text, isolated, input_bounds
│   ├── mishka_cms_core_web/             what is seen; may call the part above
│   │   ├── routes.ex            the admin pages and the public files, as a MishkaCmsCore.ExtensionRouter
│   │   ├── auth_controller.ex, controllers/   sign-in, assets, downloads, robots, sitemap, icons
│   │   ├── live/admin/          what every admin page shares: page_parts, record_page, live_page, panel, windows, ask, picked
│   │   ├── live/admin/dashboard/<page>/   index.ex and index.html.heex, one thin LiveView a page
│   │   ├── live/admin/components/   components of the admin pages
│   │   ├── table_template.ex, templates/   the DSL of gervaz table templates, and the templates
│   │   ├── ui_adapters/         the admin's look of gervaz
│   │   ├── forms/  table_actions/   what a gervaz form or row action calls
│   └── mix/tasks/               the tasks a host runs: admin_css, gettext.collect, and repairs
├── assets/                      js/: the hooks of the admin; test/: their vitest tests, run with bun
├── priv/
│   ├── admin_assets/            the admin's CSS sources and fonts
│   ├── cms_ui_kits/authoring/   the notes a kit's author writes
│   ├── gettext/                 the templates and the English catalogue
│   └── install/  share_card/  dev_seed_media/   what the wizard, the share cards and the dev seed read
├── config/                      only to run and test this repo alone
├── documentation/dsls/          the cheat sheets of our two DSLs, made by a tool
├── guides/                      agent receipts, media storage
├── test/
│   ├── mishka_cms_core/  mishka_cms_core_web/  mix/   the same paths as lib/
│   └── support/                 test router, endpoint, host pages, plugins/, one module per file
│
├── docs/
│   ├── INDEX.md                 every page, start here
│   ├── STRUCTURE.md             this page
│   ├── principles/              how we write Elixir in any project
│   ├── agents/                  how it is done here, one topic a page
│   ├── adr/                     decisions, with their reasons
│   ├── artifacts/  handoffs/    illustrated guides; work passed on
│   └── REVIEW.md  contracts.md  guardrails.md
├── .claude/
│   ├── skills/                  the steps of a job
│   ├── hooks/                   stops commands that lose work
│   └── settings.json            what an agent may do
├── .github/                     CI, thin callers of the shared workflows
├── .githooks/                   the check before a commit, the notes before a push
└── LICENSES/  REUSE.toml        the licence of each file
```

`runtime/` is the largest area:

| Folder | Holds |
|---|---|
| `resources/` | the rows, with `__changes/`, `__actions/`, `__mixins/` and the like |
| `authoring/` | the document layer: the HEEx tree, its operations, the checks before a compile, drafts, forms |
| `compilers/` | make modules, CSS and JS of the rows |
| `handlers/` | boot a site, install and upgrade kits |
| `states/` | the ETS caches each visit reads |
| `plugs/` | the site of a request, headers, health |
| `media/`  `page_form/` | stores of files; forms of a page |
| `workers/` | Oban jobs |

## Where does it go?

| You have | It goes to |
|---|---|
| a rule about data | the resource, as a validation, a change or a policy |
| code one part uses | that part's `__` folder |
| code two parts use | the closest folder that holds both; the table of helpers has the details |
| an admin page | `live/admin/dashboard/<page>/`, its route in `routes.ex` and its menu entry in `sidebar.ex` |
| something two extensions need | here, with a moduledoc that has an example, and a line in `usage-rules/api.md` |
| something one extension needs | that extension |
| something a visitor sees | the rows of the site and the components of its kits, never a LiveView or a page route here; a public route only for a file, as `robots.txt` |
| a point where others may join in | an event, fired where the thing happens, with its line in `usage-rules/events.md` |
| a rule for agents | the page of its topic; one line in `AGENTS.md` only when every task needs it |
| a reason somebody will ask for | a decision in `adr/` |

How a folder with `__` names its module, the rules for helpers, and the trees of the core, the builder and the host: the
`mishka-code-design` skill, `references/structure.md`.
