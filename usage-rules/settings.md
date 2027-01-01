# Settings

What a site or a master changes on `/admin/dashboard/settings`. Read one with `MishkaCmsCore.Settings.get/3`, a secret with `secret/2`; write
with `put_as/4`, which checks the person. A plugin adds its own on `settings:register`.

Who sets it: **both** is a value of the master for all sites that a site may override, **site** is each site's own, **master** only the
master's, **user** each person's own. A master on All sites sees every **both** and **site** setting of a tab as a list, one row a site;
`Settings.sites_with_own/1` names the sites that set one themselves.

## The core's own

**General**

| Key | Type | Default | Who | What it changes |
|---|---|---|---|---|
| `site.title` | string | MishkaCMS | both | the name of the site |
| `site.tagline` | string | empty | both | the line under it |
| `site.logo` `site.favicon` `site.app_icon` | image | empty | both | the pictures of the site |
| `site.app_short_name` `site.theme_color` `site.background_color` | string | empty | site | the web manifest |
| `site.time_zone` | string | `Etc/UTC` | both | the clock of the site: its times, its "today" and its schedules (`MishkaCmsCore.Runtime.TimeZones`). A new site is offered the one of its maker's browser, and the first site takes the one of the browser it was installed from. A `:datetime` field of a gervaz form takes its time on it |
| `site.languages` | list | the default language | both | the languages; the first is the main one |
| `site.language_urls` | select | `prefix_others` | both | which languages have a prefix in the address |
| `site.allowed_languages` `site.required_languages` | list | empty | master | what sites may, and must, publish in |
| `cms.offline` | boolean | false | both | maintenance mode |
| `cms.maintenance_message` | text | a sentence | both | what a visitor then reads |
| `runtime.render_metrics` | boolean | false | master | measure how long a component takes to draw |
| `agent.receipts` | boolean | false | master | keep a receipt of what agents write |

**Security**

| Key | Type | Default | Who | What it changes |
|---|---|---|---|---|
| `security.frame_origins` | list | empty | both | the sites a page may embed |
| `security.sign_in_per_account` `security.sign_in_per_ip` | integer | 10, 30 | master | sign-in tries, in 15 and in 5 minutes |
| `security.reset_request_per_account` `security.reset_request_per_ip` | integer | 3, 10 | master | password resets an hour |
| `security.magic_link_per_account` `security.magic_link_per_ip` | integer | 3, 10 | master | sign-in links an hour |
| `security.reset_request_cooldown` `security.magic_link_cooldown` | integer | 60, 60 | master | seconds between two emails to one account |
| `security.register_per_ip` | integer | 10 | master | new accounts an hour from one address |
| `security.change_password_per_account` | integer | 10 | master | password changes in 15 minutes |
| `security.totp_per_account` | integer | 5 | master | wrong authenticator codes in 5 minutes; a right one starts the count again |
| `security.two_step.every_site` | select | `sites` | master | two-step sign-in for the admins of every site |
| `security.two_step` | select | `optional` | site | two-step sign-in for this site's admins |
| `security.captcha.provider` | select | `none` | site | which captcha the sign-in forms ask |
| `security.captcha.check_domain` | boolean | true | site | the check must be solved on the site's own address |
| `auth.sign_in.closed` `auth.register.closed` `auth.reset.closed` | boolean | false | both | close sign-in, registration or reset |
| `auth.sign_in.sign_out` | boolean | false | both | a closed sign-in also ends the sessions |
| `auth.allowed_permissions` `auth.allowed_emails` | list | `*`; empty | both | who passes what is closed |
| `auth.providers.<id>.enabled` | boolean | false | site | sign-in with that provider |
| `auth.social.register` | boolean | true | site | a provider may make a new account |

**Media, pages and email**

| Key | Type | Default | Who | What it changes |
|---|---|---|---|---|
| `media.provider` | select | the host's `:media_provider` | site | where new files are stored |
| `media.cache_seconds` | integer | 300 | both | how long a browser keeps a file |
| `media.privacy` | select | `remove_sensitive` | site | what is taken out of an uploaded picture |
| `seo.robots.extra` | text | empty | both | more rules of `robots.txt` |
| `seo.sitemap.paths` | list | empty | site | more addresses of the sitemap |
| `share_cards.workers` | integer | 1 | master | share cards drawn at the same time, 0 to 4 |
| `mailer.provider` | select | the default of the build | site | what a site sends its email through |
| `mailer.from` `mailer.from_name` `mailer.reply_to` | string | empty | site | the sender |
| `mailer.history_days` | integer | 30 | master | how long an email's row is kept |
| `mailer.linked_history_days` | integer | 365 | master | the same for an email about a record |

**Notifications**

| Key | Type | Default | Who | What it changes |
|---|---|---|---|---|
| `notify.cms_core.user.permissions_changed` | boolean | true | both | tell admins when permissions change |
| `notify.pref.cms_core.user.permissions_changed` | boolean | true | user | the same for one person |
| `notify.retention_read_days` `notify.retention_max_days` | integer | 30, 180 | global | when read ones, and all, are deleted |

## Of the providers that ship

| Provider | Keys |
|---|---|
| Resend (mail) | `mailer.resend.api_key` (secret) |
| S3 (media) | `media.s3.access_key_id`, `media.s3.secret_access_key` (secret), `media.s3.bucket`, `media.s3.region`, `media.s3.endpoint_url`, `media.s3.prefix` |
| Turnstile, hCaptcha, reCAPTCHA | `security.captcha.<turnstile, hcaptcha or recaptcha>.site_key` and `.secret_key` (secret); reCAPTCHA also `.version` and `.min_score` |

## Made for each thing

| Key | For |
|---|---|
| `<app>.installed`, `<app>.active` | an extension on a site: when it was set up, and whether it is on |
| `sidebar.<entry>.order`, `sidebar.<entry>.visible` | the place of a menu entry |
| `dashboard.widget.<id>.<key>` | a setting of a card, for each person |
| `notify.<type>`, `notify.pref.<type>` | a kind of notification, for the site and for a person (`MishkaCmsCore.Notify.setting_key/1`) |
