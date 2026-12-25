# Words a person reads

The core brings English alone and the site translates it, and the same holds for every extension. The rule itself is at the end of this page.

- A module that shows text: `use Gettext, backend: MishkaCmsCore.Gettext`, then `gettext/1,2`
  and `dgettext/2` (the domains are `default`, `errors` and `mishka_gervaz`).
- How a message is written (MessageFormat 2, plural forms, isolates), in which language a task or a job speaks, and how a number,
  a date or a list is formatted: the `mishka-localize-image` skill, `references/languages.md`. Here a text that leaves the page is
  the API's answer, a kept log line, a mail, a CSV cell or a name, and a test compares
  through a helper that takes the isolation marks off. A sandbox or a task starts with no language, so a test sets the one it
  needs.
- A message that counts takes the count as a number and never as `Localized.number/1`, and names what it counts with plural forms. Names with "4 more" behind them are `Bidi.named/2`.
- A task of a page is started with `MishkaGervaz.Messages.start_async/4`, or its words are English.
- A list is `Localized.list/2`, `Bidi.listed/1` or `Languages.names/1`, never `Enum.join/2` with a comma.
- **What the pages of the site say to a visitor from code** is a runtime word: name its key in one list and on the event
  `runtime:translations:used_keys`, or "Remove unused" deletes it (`mishka_commerce/lib/mishka_commerce/storefront/hooks/`).
- A text that is kept in the site from then on, as the first wording of a page, is `gettext_noop/1`
  said with `Localized.plain/3` inside `Languages.speaking/2`. The page that offers it says when it is still in English.
- Texts people typed that are joined on one line (an address, the parts of a name) go through
  a bidi helper, so an Arabic part does not turn its neighbours round.
- A permission name is written whole (`~w(admin:dashboard:cms_core admin:api:cms_core)`),
  never glued from pieces; a prefix is `{:under, prefix}`.
- Text declared at compile time (sidebar items, the installer's `extra`,
  settings): `gettext_noop/1`, translated where it is drawn.
- The domain and every resource with gervaz tables or forms:
  `use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext`.
- A refusal or an error a person reads is a translated sentence (`MishkaGervaz.Errors.translate_error/2`
  for Ash errors), never `inspect/1` or an exception's text.
- Never a literal string in a template, a flash or a notice.
- **English alone.** No text in another language, and no map of texts by language, stands in `lib` or `priv`.
  The site translates: runtime words on the CMS page Translations,
  gettext in its own catalogue, where `mix mishka_cms_core.gettext.collect`, run in the site, gathers the messages of every package it
  installed. Many languages in a package drift from its code, and each site has words of its own.
- A test that needs a translated word writes it itself. A gettext message with no translation begins with `[es] ` in a test.

## The rule

Hard rule 18 in full. **Every word a person reads goes through gettext, the CMS's way**: the backend is
`MishkaCmsCore.Gettext`, here, and every extension uses it. No literal string in a
template, a flash or a notice, and never `inspect/1` or an exception's text for a refusal: it is a translated
sentence. Messages are MessageFormat 2; text that is stored or leaves a page is
`MishkaCmsCore.Localized.plain/3`; a permission name is written whole. **An extension brings
English alone**: no text in another language in `lib` or `priv`.
The site translates it: a visitor's words on the CMS page Translations, the rest in its own catalogue, gathered by
`mix mishka_cms_core.gettext.collect`. Placeholders, plurals, stored text, permission names and other processes. The way for each kind of text: `docs/agents/words.md`.

## Words of the core that need care

- This repo owns the backend and the templates `priv/gettext/*.pot`, so a new or changed message comes with
  `mix gettext.extract --merge`. `priv/gettext/en` is the only catalogue; no other language is added.
- The sentence of a refused sign-in is the same for an unknown address and a wrong password.
- Names of areas and permissions are read by an admin who is no developer: say what the person can do.
