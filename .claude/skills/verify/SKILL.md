---
name: verify
description: See a change to Mishka CMS Core working as a visitor, a site admin or a master would, in a running CMS. Use it after a change to a page, a component, an action, a permission or a plugin and before saying it works, or when someone asks to run, try, check or show it.
---

# See it work

A green suite says the code does what its tests ask. This says a person can use it. Test data only.

## 1. A CMS with Mishka CMS Core in it

Mishka CMS Core has no app of its own: it is the engine inside [Mishka CMS](https://github.com/mishka-group/mishka_cms). When a
CMS that loads this checkout is running already, and is yours to use, go to step 2. Otherwise:

1. Link this repo, and each Mishka repo you change, into `mishka_cms/__extensions/`.
2. The host takes the folders by itself (`mishka_dep` of its `mix.exs`); a changed `mix.lock` there is not committed.
3. In `mishka_cms`, with a database name and a port nobody else uses:

```bash
export DB_NAME=<a name of your own> PORT=<a free port>
mix deps.get && mix assets.setup
mix dev_reset                        # drops and remakes $DB_NAME, never on a database somebody uses
mix copy_js_assets
mix run priv/repo/dev_seeds.exs
mix phx.server
```

4. Open `/admin/dashboard`; the dev seed made the sites and their users.

## 2. Sign in

| Who | Where |
|---|---|
| owner of a site | `http://localhost:<port>/auth` |
| somebody with no permission | the site's `/auth` |
| a master | `http://localhost:<port>/auth?master_user=true` |

Their accounts and password are those of the dev seed, `lib/mishka_cms_core/dev/generator.ex`. Write the
password nowhere.

## 3. Use what you changed

- A page, layout, component or error page: change it under `/admin/dashboard/runtime/...`, open the site on its own host, and see
  the draft, the published page and the version history.
- A setting: `/admin/dashboard/settings` as a master in Global, then on a site, then as that site's admin.
- Accounts and sign-in: `/admin/dashboard/account/users` and `/auth`, with a wrong password, a spent link and two-step sign-in on.
- Media: upload a file, a wrong type and one that is too large; mail: the test email of the Settings page, read in the dev mailbox.
- What an extension stands on: open a page of `mishka_blog` or `mishka_document` too.
- Do it wrong: an empty form, a bad value, the same link twice, a link changed by hand.
- Do it as a master on All sites and as a site admin, on a phone's width, on a second site.

## 4. One thing that must be refused

| Try | The answer |
|---|---|
| open `/admin/dashboard/runtime/pages` as somebody with no permission | the page does not open |
| read or change a record of another site as a site admin, by its id in the address | not found, the same as for an id that does not exist |
| sign in as a site user on another site's host | the answer of a wrong password |
| save a setting of the master as a site admin | refused, and the field is not offered |

## 5. Show it

What you did and saw (a picture with its address), what was refused and with what sentence, the errors of the browser
console and server log or that there were none, and what you did not try. A wrong page is a finding even if your change
did not cause it: name it, fix it only when it is part of the task.
