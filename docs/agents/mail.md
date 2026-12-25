# Emails: for an agent who has one sent

Read this before an email leaves the CMS. The core has the door every email goes through; which emails there are, and their words, belong
to who sends them. An extension with many emails follows mishka_commerce (`mishka_commerce/lib/mishka_commerce/mail/`, its ADR 0051): an email
is a row before it is sent. "The parts", "To add an email" and most of "What must stay true" below describe that shape.

What the core has:

- **The door**: `MishkaCmsCore.Mail.email/2` fills the site's sender, `MishkaCmsCore.Mail.deliver/2` sends. It writes a row of
  `MishkaCmsCore.Mail.Delivery`, and a job on the `mail` queue sends it, with the email sealed and no key in its arguments. The
  moduledoc of `MishkaCmsCore.Mail` is the contract, with the events on the way.
- **The providers**: `MishkaCmsCore.Mail.Provider`. Resend ships, and a mailbox for development. A site with none sends nothing, and never
  through another site's.
- **The emails of the accounts**: confirmation, sign-in link, password reset, invitation, the notices of two-step sign-in. Their senders
  are in `lib/mishka_cms_core/accounts/user/senders/`.
- **In a test** the Swoosh test adapter gets the email and mail runs inline: assert on `purpose` or the address, since an account a
  test makes gets its own confirmation email.

## The parts

| Part | What it does |
|---|---|
| one door | `post/3` for an email that is due, `heard/3` for what a provider says later, `forget/2` for an address that is erased |
| the kinds | which emails there are, each with its heading, text and button; a plugin adds one through its contract |
| the template of a site | the words and the switch the site chose, read and written through one module |
| the letter | one message to one person, and the job that sends it; what is checked as it leaves |
| the moments | when each goes, from the signals of the records |
| the writer | makes a sheet; one module draws it as HTML and one as plain text |
| the pages behind a link | pages of the site ([visitor-pages.md](visitor-pages.md)); a press on one is a `POST` |

## To add an email

1. One entry in the list of kinds, with its heading, text and button in English and in no other language.
2. Say when it goes: from a signal, or with the door in the transaction of what happened.
3. If something may take the reason for it away before it leaves, say so where it is asked again as it leaves.

## What must stay true

1. A letter is one row for each `email`, `once` and `channel`. Nothing sends without one, so nothing is sent twice.
2. The row is written with what happened, or by a job written with it. The text is written as the job runs.
3. Whether it may still go is asked as it leaves: the switch, the consent, the stop link, the state of the record.
4. An advert needs a yes to emails and has the stop link; an email the person asked for has the link and needs no other yes. An
   email about something they did has neither.
5. A test record never has a real address in its letter, and no way of a plugin gets it. It goes to a test address the site named or
   to nobody.
6. The preview and "Send a test" have made-up data, never a person's. A test goes to the address of whoever presses.
7. The address, the name and the reason a provider gave are behind the permission for the people they belong to, by field policy.
8. A link has a key of its own, the page behind it changes nothing on a `GET`, and nothing of it is logged by us. A key nobody
   has reads as one that worked, so nobody learns who is written to.
9. A text is saved only when every word in braces is known. All that is typed is text and never HTML.
10. A step that can be taken back is told a minute after it, so one that is taken back tells nobody.
11. Each English text is a key of the site, named on `runtime:translations:used_keys`. What the site wrote in the template wins over
    its translation, and that over the English.
12. An email is written of the moment it leaves. Where more than one text may be true, the kind has them all and one is picked
    then: a parcel that left is not told "we are packing it". A new promise in a text needs its line there.
13. No email a person must be able to stop goes out while the site does not show the page that stops it.
14. A link between two pages behind a link is an `href` and never a `navigate`: a header of the page stays with a `navigate`.

## Traps

- `{days}` in a text is `%{days}` in its key: a brace alone is a literal to MessageFormat 2. One place fills. A translation of the
  heading alone counts for nothing: both or none.
- Give `Translations.register/2` each key once: a core before its pull request 241 drops the whole call, and says nothing, when
  one is there twice.
- What is written answers for exactly one language, and what a person gets comes with the language it was found in. Lay out by
  the second.
- A preview of HTML with a `<style>` takes the page's nonce: without it the browser drops the style.
- The core's mailer reports taken and failed, not bounced or opened. "Opened" is a dash until a plugin says it.
- The error of a text uses `%{word}`: gervaz fills those and no others.
