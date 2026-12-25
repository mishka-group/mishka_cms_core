# Tables and forms: our look on mishka_gervaz

Every table and form is gervaz's (AGENTS.md, rule 6); what is ours is how it is drawn. How a page is put together:
[admin-pages.md](admin-pages.md).

Here the resources in `lib/mishka_cms_core/runtime/resources/`, `accounts/`, `notify/`, `mail/` and `activity/` declare them, all with the
adapter `MishkaCmsCoreWeb.UIAdapters.Admin`, which the extensions use too. Our own templates are in
`lib/mishka_cms_core_web/templates/` (`ActivityTimeline`, `NotificationCard`, `RecordActivity`, `VersionHistory`, and the shared `CardChrome` and
`SiteCell`), made with the DSL `MishkaCmsCoreWeb.TableTemplate`. `page.ex`, `layout.ex` and `redirect.ex` are the ones to copy. There is no
page with every piece and sample rows.

## The rule

Hard rule 6 in full. **mishka_gervaz for every table and every form, no exception** (owner, 2026-12-21): declared in the resource's DSL, never
a hand-written `<table>`, `<form>`, `<.form>` or input. When its look or shape cannot draw what the design shows, the
answer is a custom adapter, template or field type **inside this repo**, still run by gervaz
(`docs/agents/tables-and-forms.md`), never a page of its own markup. A visitor's form is a kit component. First read how the other Mishka extensions declare the same
kind (`docs/agents/working.md`, "Learn from the existing code") and follow that shape. What gervaz cannot do and several
extensions need goes into gervaz, on its one branch.
When a list needs a shape the stock template cannot draw, write a custom template
(`use MishkaGervaz.Table.Behaviours.Template`), as `MishkaBlogWeb.Templates.PostCard` does, not a hand-written page.

## Pick a piece

What gervaz's stock template and field types cannot draw is a template or a field type of our own. mishka_commerce has one
for each need below, in `mishka_commerce/lib/mishka_commerce_web/`; read the nearest before writing one:

| You need | See there |
|---|---|
| rows, cards, lanes, a grouped list, a stream | `templates/` |
| cells typed in and saved together | `templates/edit_grid/` |
| cards in an order a person changes | `templates/step_cards.ex` |
| a row's one next step, a switch, a button that opens a form | `templates/actions/` |
| a form in cards, with a preview beside it, to read only, or asking for a reason | `form_templates/` |
| a form in a window or a drawer | `shared/form_window.ex` |
| an amount, a rate, countries, rows of conditions, a choice with pictures, a plugin's settings, a measure | `field_types/` |
| a pill, a glyph, a fact, a switch row | `ui_adapter/` |
| a refusal in words | `shared/refusal.ex` |

A page in the test router that draws every piece with sample rows is where the next person finds the nearest one and copies its
resource.

## A table

It names `template`, `ui_adapter` and `template_options` in `presentation`, and its gate in `events`
([admin-pages.md](admin-pages.md)).

- **`keep_loaded_records true`** for a template that draws from the records again: a grid, a grouped list, cards in an order.
  Without it a grid opens empty.
- **A column says its place on a phone** in `extra`, such as `%{phone: :title | :aside | :line | :pill | :hide}`, and the
  template reads it.
- **A cell that can be wrong**: `check: {module, function}` in the grid's `template_options` is given
  `%{record:, changes:, seen:}` and the state, and answers `%{column => words}`. It runs on each change and before `save`,
  and one wrong cell stops the whole save. What `save` itself refuses does not
  stop the other rows.
- **A `static true` column's `render` is given only the fields in its `requires`**, not the record: name a calculation there too.
- **`fixed_filters` are read once**, as the table mounts. A switch that changes them changes the table's `id` too.
- **On a phone**: a second line is read whole (`truncate max-[980px]:whitespace-normal`), and what is pressed is 44 px high,
  by padding with the same negative margin where the row must not grow.
- **A row action with a line under its name**: `render` a function component and put the line in `ui extra %{note: fn -> ... end}`.
- After a page's own Undo the rows are drawn in the table's order again, not where they come back.

## A form

- One `validate present(:field)` for each field: a list of them says "is required" on the filled ones too.
- A form with a switch between ways (`visible &by_postcode?/1`) does not send what the chosen way hides, so it cannot refuse,
  and it is there again for who switches back (`form_templates/chosen.ex` of mishka_commerce is a `submit` that does it).
- **A search picker takes what was typed**: a text that is exactly one of the choices is taken, and any other is refused on the
  field, so a save never says it kept what it dropped (`form_templates/typed_pick.ex` there). A test holds every form with a
  field in `mode :search` to it.
- The site of a form comes from one shared field, which offers sites only.
- A window that names its record takes the title as a function of it, `title={&gettext("Change {$name}", name: &1.name)}`: the
  page can show another record by the time it opens. Any other press on a record chosen on the page sends its id.
- A page with a secret form is `use Phoenix.LiveView, log: false`.
- **A whole number a person types** takes "1,250" and Arabic digits, and keeps a wrong text in the box with a sentence that
  says what to type (`field_types/whole.ex` there), which `:number` does not.

## What must stay true

- **Who did it is a calculation**, never a load of the user: the reader may not be allowed to see the account
  (`mishka_commerce/lib/mishka_commerce/resources/__calculations/done_by.ex`).
- **A template hides what gervaz's stock one hides** and asks one gate, never a rule of its own; a test compares the two.
  The resource's policies are the first lock.
- **How a piece looks is changed in the adapter**, once, never on a page.
- **What gervaz cannot do and others need goes to gervaz**, and `FRICTION.md` has its row.
- **Numbers in different units are never summed or put in one order**, amounts of two currencies first of all: go unit by unit
  and say so.

## Traps already met

- A row or a card drawn again without an `id` is another element to the browser and the keyboard is lost.
- `preload` of a table takes names only; a load of a load goes in the action: `prepare build(load: …)`.
- A column's `render` is given the value; the record comes with `static true` and `requires`.
- A key of a form's `defaults` is taken as the field of that name: call a list of choices `row_choices`, not `rows`.
- A row's menu is drawn only when `actions_layout` names it in `dropdown`; a page's own address keys stay only in
  `preserve_params`.
