# Keys, secrets, webhooks and calls to the outside

Read this before Mishka CMS Core keeps a secret, hands out a key, or tells or asks anything outside the server. For keys and
webhooks an extension hands out, the shape is the one of mishka_commerce (`mishka_commerce/lib/mishka_commerce/extend/`, its ADRs 0055 to 0059 and 0080 to 0083).
What a repeated call does: [jobs-that-run-twice.md](jobs-that-run-twice.md).

What the core has:

- **Secrets of a site**: every `:secret` setting (the key of a mail, captcha, media or sign-in provider), sealed in its row. Read one with
  `MishkaCmsCore.Settings.secret/2`, never `get/3`; the page shows a hint of it and never the value.
- **Secrets of the installation**: `:token_signing_secret` and `:code_signing_key`, given by the host's configuration.
- **Links that are keys**: sign-in, reset and confirmation links (`MishkaCmsCore.Accounts.Token`) and the preview address of a draft.
- **Calls out**: `MishkaCmsCore.Runtime.SafeFetch` for an address somebody typed, and the client of each provider in `mail/providers/`,
  `captcha/providers/` and `runtime/media/providers/`.
- **No webhook and no key for others.** The admin JSON:API opens with the token of a signed-in user.

## What must stay true

1. **A secret goes one way**: into the form and into the row, sealed. No page, log, event, history or JSON has it. The plaintext of
   a new key and of a signing secret is in the metadata of the answer once, and in the page until its window closes.
2. **A secret is sealed and opened with its place**: the site, the resource and the field. A sealed text from anywhere else is a
   text somebody typed.
3. **A key is known by its SHA-256.** One door opens it, gives one answer for a wrong, revoked and ended key, and the rights the key
   has now: never more than its maker holds at that moment.
4. **An address is judged as it is saved and again before each call**, and the call goes to the address that was judged
   (`SafeFetch`). No redirect is followed. What was answered is kept as a number, never as a text.
5. **A body has no email, name or address of a person.** A new field of it is named by hand.
6. **Off means nothing is sent**, and nothing of meanwhile later.
7. **What the outside must hear for sure is a row**, written in the transaction of what it tells, only when somebody waits, and
   handed on by a job. A notice to the plugins of this server may be lost.
8. **PubSub carries an id and a site** and nothing else of a row, since each subscriber would read a secret in it.
9. Keys, webhooks, deliveries and runs are the site's: another site's cannot be read, pressed or guessed.
10. What a plugin raises is caught where it is asked, counted, and shown by the name of the error. Its message is never kept, sent
    or shown.

## Secrets and AI

Hard rules 11 and 29 in full.

- **No secrets** in files, issues, commits or chat. The keys of a provider are `:secret`
  settings of the site, handed only to the client that uses them.
  What a failure may say of a person: [errors.md](../principles/errors.md).
- **AI only through Mishka Automation**: Mishka CMS Core names no model and calls none, and does not know Automation. What it gives is
  the door: `MishkaCmsCore.Agent.Actions` makes tools of a domain's actions, `agent:operations` names the writes a receipt is kept
  for, `agent:prechecks` looks at a call first, and `MishkaCmsCore.Runtime.AgentHeex` reads a template an agent wrote before it is
  stored. An agent acts with the permissions of the person it works for (`guides/agent-receipts.md`).

## To add

- **An event for the outside**: its name, its notice, its words, and what it carries. A name that went out is never changed.
- **Somebody who must hear for sure**: a listener that keeps the id of what happened in a unique row, since it may be handed the
  same one twice, and does the slow work in a job of that row.
- **A right of a key**: a name with the permissions it stands for.
- **An incoming webhook**: a route of `:api` ([extension-wiring.md](extension-wiring.md)) that checks its own signature on the raw
  body, writes a row and answers. The work is a job of that row.

A webhook that fails for long is turned off by itself and says so, a site has a limit of how many it may have, and a test call has
a pace.

## Traps

- The list of plugins is the installer's registry. No table of ours says which plugin is there.
- A resource with a `before_transaction` and a policy that is a filter is refused by Ash on create, unless the action says
  `allow_post_action_authorization? true`.
- A delivery names a webhook that may be removed, so the resource has a read with the removed ones and one without.
- A function that works out what to tell is asked in the transaction and again after it: it reads and never writes.
- Counts of runs are kept in memory and written once a minute, so a page is up to a minute late; a test writes them at once.
