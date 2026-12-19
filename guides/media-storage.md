# Media library storage

The default provider is `"local"`. Local files keep their addresses and use the host's uploads directory. You can use a private S3 bucket for new library files and their image variants. Visitors still use the site's `/uploads/…` addresses.

## Upgrade the host

1. Run `mix ash.codegen media_storage`. Review the migration, commit it with its snapshots, then run `mix ash.migrate` before starting the new code. The migration gives existing rows the provider `local` and a null `storage_key`. Reads use the existing unique index on active paths per site.
2. Put `plug MishkaCmsCore.Runtime.Media.Delivery` after the host's uploads gate and before the uploads `Plug.Static`. Keep `Media.Derivatives` after the static plug. The gate still controls access to offline or inactive sites.
3. Run the host's existing Oban `media` queue. It generates variants and removes old objects.
4. Keep the local directory and its backups. This change does not move existing files, page form attachments, generated share cards or site icons.

## Try S3

Add these dependencies to the host. Local-only installations need neither one. This example pins the [AshStorage service](https://github.com/ash-project/ash_storage/tree/dd6a99bfb206432fd7e7e21c47fe725b35180765) used for testing while its S3 interface is under development.

```elixir
{:ash_storage, github: "ash-project/ash_storage", ref: "dd6a99bfb206432fd7e7e21c47fe725b35180765"},
{:req_s3, "~> 0.2"}
```

Use a private bucket and a dedicated key. The key must read, write, check and delete objects. A missing key must return 404. On AWS, grant `s3:ListBucket` on the media bucket for [HEAD requests to missing keys](https://docs.aws.amazon.com/AmazonS3/latest/API/API_HeadObject.html). Keep backup credentials separate.

### Pick the store per site

On **Settings → Media** (`/admin/dashboard/settings?tab=media`), the Storage group's **Where new files are stored** picks the store for one site: this server's disk, the S3 bucket (offered when the two dependencies above are installed), or a store an extension adds. A master picks the site in the scope picker first; a site admin changes only their own site. A site with no choice uses `:media_provider` from the app env (default `"local"`).

When S3 is chosen, the same group shows the site's own bucket: **Bucket**, **Region**, **Endpoint** (a public `https` address, empty for AWS), **Folder in the bucket**, and the sealed **Access key ID** and **Secret access key**. Only a master sets the **Endpoint**, for any site they pick; a site admin sees it read-only and sets the other fields. The fields are checked when saved (`MishkaCmsCore.Runtime.Media.Providers.S3`'s `guardedstruct`). A site that names a bucket uses only its own fields and keys; a site that names none uses the deployment's bucket below. Changing a site's bucket does not move its files: rows stored in the old bucket are read from the bucket the site names now, so copy the objects first.

### The deployment's bucket

Set `MISHKA_MEDIA_ACCESS_KEY_ID` and `MISHKA_MEDIA_SECRET_ACCESS_KEY` in the runtime environment (or name other variables with `:access_key_id_env` and `:secret_access_key_env`). In `config/runtime.exs`, set the bucket and service options. This example uses the [Tigris S3 endpoint](https://www.tigrisdata.com/docs/sdks/s3/). For AWS, omit `endpoint_url` and use the bucket region.

```elixir
config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Providers.S3,
  bucket: System.fetch_env!("MISHKA_MEDIA_BUCKET"),
  endpoint_url: "https://t3.storage.dev",
  region: "auto",
  prefix: "library/"

config :mishka_cms_core, :media_provider, "s3"
```

### Read pool

Every visitor reading a file from S3 holds a connection of the read pool until the read ends, or for 60 seconds without a chunk taken. Two developer options, for every site, set it in the same config:

| Option | Default | Meaning |
| --- | --- | --- |
| `:read_pool_size` | `50` | The most reads of one endpoint open at once. Raise it for many large videos. |
| `:read_pool_timeout` | `5000` | Milliseconds a read waits for a free connection before the visitor gets a 503. |

```elixir
config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Providers.S3,
  bucket: System.fetch_env!("MISHKA_MEDIA_BUCKET"),
  read_pool_size: 100,
  read_pool_timeout: 10_000
```

### A local or test S3 server

A site's **Endpoint** is set by a master and must be a public `https` address, so the CMS is never pointed at a service of its own network. For a local or test S3 server only, such as MinIO on your machine, list its address under `:allowed_endpoints`: an endpoint passes when its scheme, host and port are those of one listed. Leave it out in production.

```elixir
# config/dev.exs or config/test.exs, never config/runtime.exs of a production release
config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Providers.S3,
  allowed_endpoints: ["http://127.0.0.1:9000"]
```

### A provider of your own

A provider is a Mishka Installer plugin on `media:providers`. To add one, implement `MishkaCmsCore.Runtime.Media.Provider`, use `MishkaCmsCore.ProviderRegistry, event: "media:providers"`, and supervise the plugin in your extension. Give each store a stable, unique ID. Reserve `local` for the built-in filesystem provider. Every callback gets the site's ID and an options list; `presign/3`, a short-lived address a browser fetches, is optional.

### Private files of an extension

An extension that keeps private files of its own, with per-site settings of its own, uses the same providers through `MishkaCmsCore.Runtime.Media.Provider` and passes its store as `store:` in the options of every call: `[root: folder]` for `Providers.Local` (a folder outside everything the host serves), or the bucket's `:bucket`, `:region`, `:endpoint_url`, `:prefix`, `:access_key_id` and `:secret_access_key` for `Providers.S3`. Keys start with the site's ID.

```elixir
alias MishkaCmsCore.Runtime.Media.{Provider, Providers, Range}

store = [root: "/var/lib/my_extension"]
:ok = Provider.put(Providers.Local, site_id, "#{site_id}/report.pdf", path, "application/pdf", store: store)
{:ok, path} = Providers.Local.path(site_id, "#{site_id}/report.pdf", store: store)

bucket = [bucket: "reports", region: "us-east-1", access_key_id: id, secret_access_key: secret]
{:ok, url} = Provider.presign(Providers.S3, site_id, key, store: bucket, expires_in: 300, filename: "report.pdf")
```

The local provider signs no address (`{:error, :unsupported}`): your own route checks who may read the file and sends it, with `Range.parse/2` for a `Range` header as media delivery reads it.

## What happens to a file

- The CMS checks and stages uploads as before. The S3 service uses one PUT and holds the file in memory for that request, so the CMS upload limit (50 MB for a form, 10 MB for an agent's file) is also the memory one upload takes. Downloads stream through the host and support HEAD, conditional requests and single byte ranges.
- Before the PUT, a purge job for the new version is queued outside the database transaction and scheduled an hour ahead. If the write commits, the job finds its row and leaves the object; if the process exits between the PUT and the commit, the job removes the object nobody owns.
- A file of an open site may be cached for **How long browsers may keep a file** on the Media tab, 300 seconds by default (`public, max-age=300`, or `public, no-cache` for 0): a master sets it for every site in the Global view, a site's admin for the site. A file of an offline or switched-off site answers `private, no-cache`. For local files the host puts `MishkaCmsCore.Runtime.Media.CacheControl` before its uploads `Plug.Static`, which sets the same header; share cards and icons stay immutable. An `If-None-Match` with the version's tag, its weak form, a list naming it or `*` answers 304.
- A site's favicon stored in a bucket is read once and kept in the site's icon folder; an archived picture's thumbnail in the media library is read with the page's rows, not while it is drawn.
- The site and public path identify the active row. The row selects the provider and private version key. Unavailable storage fails closed. The host never redirects a visitor to a bucket.
- A replacement uses a new version. The public path stays the same unless the file extension changes. The old version is queued for deletion in the database transaction. An archive hides the original and all variants. A restore uses the same bytes. Permanent deletion queues their removal.
- To use local storage for new records, set `:media_provider` to `"local"`. Keep the S3 plugin, credentials, bucket and prefix in place. Existing S3 rows still use S3 for reads, replacement and deletion. Do not drop the columns or switch back to an older Core while those rows exist.
- Back up the database and objects together. Review failed Oban jobs.
- A purge of a deleted site runs with the deployment's bucket, since the site's settings are gone with it: objects in a site's own bucket are left there.

## Telemetry

- `[:mishka_cms, :media, :storage, :start | :stop | :exception]` wraps every provider call, metadata `%{provider: id, operation: :put | :head | :stream | :delete | :presign, site_id: id}`, and `:outcome` (`:ok`, `:not_found`, `:unavailable`, …) on `:stop`. `:stream` is measured until the provider answers, not until the visitor's download ends.
- `[:mishka_cms, :media, :purge, :start | :stop | :exception]` wraps each purge job, metadata `%{site_id:, provider:}` and `:outcome` (`:purged`, `:owned` when a row still uses the version, `:invalid_object`, or the provider's reason).

## Events and agent tools

Media fires Mishka Installer events after the database commits, with the record and `%{site_id:, actor:}`: `cms_core:media:after_form_upload` (and `after_master_form_upload`, `after_create`, `after_master_create`) for an upload, `cms_core:media:after_replace` when an update stores a new file, `cms_core:media:after_destroy` (and `after_master_destroy`) for an archive, `cms_core:media:after_unarchive` (and `after_master_unarchive`) for a restore, and `cms_core:media:after_purge` (payload `%{id:, site_id:, storage_provider:, storage_key:}`) once a version's objects are deleted.

Agents and workflows reach the library through the Runtime domain's actions (`runtime:media:<action>`): `read`, `upload_content` and `upload_from_url` (with their `master_` twins), `replace_content` and `replace_from_url` (with their `master_` twins), `destroy` to archive, `unarchive` to restore, and `update`. An address an agent names is downloaded only after the person agrees. No action or read returns a bucket's keys: they are sealed settings, written and cleared only.

## Check it

In the Core checkout, run `mix test test/mishka_cms_core/runtime/media/provider_test.exs`. The tests register a private store with Mishka Installer and need no S3 account.

For the optional service test, use a disposable private bucket. Add the two dependencies above to a local Core checkout for the test, run `mix deps.get`, then set `MISHKA_TEST_S3_BUCKET`, `MISHKA_TEST_S3_ENDPOINT`, `MISHKA_TEST_S3_REGION`, `MISHKA_TEST_S3_ACCESS_KEY_ID` and `MISHKA_TEST_S3_SECRET_ACCESS_KEY`. Run `mix test test/mishka_cms_core/runtime/media/s3_test.exs`. Each run uses its own random prefix. Check the bucket for leftover test objects if a run is interrupted.

`test/mishka_cms_core/runtime/media/s3_sites_test.exs` also needs `MISHKA_TEST_S3_BUCKET_A` and `MISHKA_TEST_S3_BUCKET_B`, two more buckets with the same keys, and an endpoint the test lists in `:allowed_endpoints`, such as a local MinIO at `http://127.0.0.1:9000`. It gives two sites a bucket each and checks that one site's objects never answer on the other, and that a site moved from disk to S3 keeps serving its disk files.
