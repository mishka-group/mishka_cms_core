# Pages a visitor sees

Every page a visitor sees is a page of the site: a runtime page made of blocks its owner edits in the page builder, brought by the
installer. The core owns the runtime that serves them, and brings the starter pages of a fresh site; an extension brings its own. The ones
to read: `mishka_blog`, `mishka_document`, and `mishka_commerce/lib/mishka_commerce/storefront/`.

How a visit goes through the core:

1. `MishkaCmsCore.Runtime.Plugs.SiteLookupPlug` finds the site by its host; an offline or unknown one stops there.
2. The host's `MishkaCmsWeb.RuntimeLive` finds the page. An address no page has asks for a redirect, then for a moved page.
3. `MishkaCmsCore.Runtime.PageSource` reads what the page shows, once; then `Runtime.SiteLayout` (the frame) and `Runtime.Seo` (the head).
4. The compiled module of the page draws. `lib/mishka_cms_core/runtime/compilers/` made it when the row was saved.

What the core shows a visitor itself: the starter pages (`lib/mishka_cms_core/install/starter_content.ex`), the sign-in pages, the error
pages, `robots.txt`, the sitemap and the icons.

## What the CMS has

Hard rule 30 in full. **Use what the CMS has**: the log is Activity, notices go through
`MishkaCmsCore.Notify.deliver/2`, emails through `MishkaCmsCore.Mail`, the Overview cards are
`MishkaCmsCore.Dashboard.Widget` widgets, people and permissions are the CMS's. A public page is
kit components on an installer-made CMS page, never a public LiveView nor a controller that
draws HTML (every page a visitor sees is a page of the site).

## The parts

| Part | What it does |
|---|---|
| the pages, blocks and words of a fresh site | written by an extension's `provision.ex` through `MishkaCmsCore.Runtime.ExtensionProvision`, only what is missing |
| where a page is | found by the `record` in the page's `extra`, never by its path: the owner may move it |
| what a page reads | a hook on `runtime:page:source`, read once for its head, frame and blocks |
| who looks | one shape: the language, the person, the site |
| head, frame, sitemap, a moved page | hooks |

An address of an extension's own answers only with a press (`POST`, then 303), a hop, a redirect or a file.

## Change a block of an extension

1. Edit its source in `priv/kit_src/<name>/`: `template.heex` or `component.json` (what an owner may set, in `attrs`).
2. The build task of the kit writes the bundle, `priv/cms_ui_kits/<app>.json`. Never edit that file.
3. A new sentence is `t("...")` in English, and nothing more: a site gets a row for it in each
   of its languages, to translate on the CMS page Translations.
4. A site that is there keeps its own block until its owner takes the new one, in the CMS's own window
   "check and repair". A block somebody edited is changed only when they tick it.

A block has no rule and no query. When one needs a new fact, the item it is given gets it. A block of a plugin draws nothing
while its plugin is off.

## In which language

- A visitor reads in order: their language, those it falls back to, the main one, the others. A record is
  told in the first live words of it, and is never left out for want of a translation.
- A record's page in a language with no words of its own answers at the slug of the words it shows. The `canonical` of the head is
  the address of the language those words are in, and `hreflang` names only languages there are words in.
- A language falls back as the CMS says (`TranslationsState.chain/2`), never by cutting a code at its dash: `zh-Hant` is not `zh`.

## What must stay true

1. Every read of a visitor goes through `public_*` actions with the visitor as `actor`. `authorize?: false` is only for counts of
   things that are no secret.
2. A public field a guest may not read is closed with `field_policies` and cannot be filtered or sorted by ([ash.md](ash.md)).
3. An address never fails and never tells: an unknown parameter is not read.
4. What a plugin keeps back is nowhere: page, list, search, feed, sitemap, rich data. All of them ask one function.
5. A page works with no JavaScript as far as looking goes, right to left, dark, at 360 px, and by the keyboard.
6. A page opened by a key changes nothing on a `GET`, and its headers keep it out of caches and indexes.

## What a page reads

A page is read twice for each visit, for its HTML and for its socket, so a query here counts double.

- **What two of its parts need is read once** in the source. It lives as long as the page is looked at and no longer.
- **A list costs the same for one row and for a hundred.** A list counts what there is only when its first page is full, and stops
  counting at a thousand.
- An extension holds the number of queries of each page in a test, with 1, 8 and 100 rows. When a new block has to read, raise its bound
  on purpose.

## Traps

- A block that keeps state draws one plain HTML tag at its root: put what has an `:if` inside a `<div class="contents">`. A form with
  `phx-change` has an id, or what was typed is lost with the connection.
- An order that adds up something for each row reads a large site row by row. Add up once for the site.
- A search index is used only when the query asks the same expression letter for letter. A changed SQL function is a new version of
  the extension and a new index.
- A page and a component are compiled into modules of the node: a test that draws one is `async: false`.
- A field with `filterable? false` cannot stand in the `where` of a trigger or in a plugin's filter, not even without a policy: the
  job then fails and says so only in the log. A field only a job reads is `public? false`.
- What is kept in memory for a site is dropped by a notice: a test that writes around the actions sees the old value.
