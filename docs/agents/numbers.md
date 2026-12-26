# Numbers: totals, cards and what waits for a person

Read this before a page shows a sum, a count over many rows, or a card of an overview. The shape is the one of mishka_commerce
(`mishka_commerce/lib/mishka_commerce/numbers/`).

The core keeps no totals: its numbers are counts read when a page asks. The cards of the dashboard are the widgets in
`lib/mishka_cms_core/dashboard/widgets/`, each with its own read; the counts in the menu are `MishkaCmsCore.Sidebar.Counts`. The board
and the widget contract are the core's own, so a fault in them is fixed here.

What the words mean (what counts, a day, "before") is written once, in the moduledoc of the module that counts. A page uses it, and
sums nothing itself.

## What must stay true

- **A total moves in the transaction of what it counts.** One row for each site and day. Lock today's row first, older days after it,
  newest first; whatever counts days again holds them in the same order.
- **What is made to try things out moves nothing**, and two units (two currencies) are never added up.
- **A sum is read as the person who asks**: one scope that names the site and carries the policies. Never
  `authorize?: false` for a number. A query taken with `data_layer_query` names its site in the filter, and has a test with two sites.
- **A number beside a menu entry is the whole site's.** Where the page lists some people fewer rows, the entry names who reads all
  of them (`count_permissions` of `MishkaCmsCore.Sidebar.Item`), and nobody else is shown it. Left out, everybody who sees the
  entry is; an empty list or a wrong value shows it to nobody.
- **One grouped read for a card**, however many rows. A test counts them.
- **A day is the site's**, not the one of UTC ([admin-pages.md](admin-pages.md)).
- **What waits for a person is one line with one path that settles it**, from the area it belongs to. The bell asks for it on every
  page of the admin: one aggregate, no list.
- A change against before is nil when there was nothing before.
- There is a way to count days again, as after an import.

## A card of an overview

A module with a `load` and a `render`, and one entry in the table of the cards: its id, who may see it, and the topics that make it
old. The read is guarded, so one that raises becomes the card's own short error with "Try again". The board
(`MishkaCmsCore.Dashboard.Board`) loads it, moves it, hides it and keeps that for each person. A plugin's card comes through the
same table.

## Traps

- `Ash.can(query, user, alter_source?: true)` runs the query itself and answers one **without** the policies in it. Give
  `run_queries?: false` too.
- `Ash.aggregate!` refuses a filter on a field with `filterable? false`: put the condition in a private calculation.
- The hook of the board is given no person: what depends on them is said after the board is attached.
- `sum/1` of a bigint is a Decimal: `type(sum(...), :integer)`.
- A drawing takes a number as a float. Nothing else may.
