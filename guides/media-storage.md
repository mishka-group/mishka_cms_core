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

Set `MISHKA_MEDIA_ACCESS_KEY_ID` and `MISHKA_MEDIA_SECRET_ACCESS_KEY` in the runtime environment. In `config/runtime.exs`, set the bucket and service options. This example uses the [Tigris S3 endpoint](https://www.tigrisdata.com/docs/sdks/s3/). For AWS, omit `endpoint_url` and use the bucket region.

```elixir
config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Providers.S3,
  bucket: System.fetch_env!("MISHKA_MEDIA_BUCKET"),
  endpoint_url: "https://t3.storage.dev",
  region: "auto",
  prefix: "library/"

config :mishka_cms_core, :media_provider, "s3"
```

A provider is a Mishka Installer plugin on `media:providers`. To add one, implement `MishkaCmsCore.Runtime.Media.Provider`, use `MishkaCmsCore.ProviderRegistry, event: "media:providers"`, and supervise the plugin in your extension. Give each store a stable, unique ID. Reserve `local` for the built-in filesystem provider.

## What happens to a file

- The CMS checks and stages uploads as before. The S3 service uses one PUT and holds the file in memory for that request. The CMS upload limit still applies. Downloads stream through the host and support HEAD, conditional requests and single byte ranges.
- The site and public path identify the active row. The row selects the provider and private version key. Unavailable storage fails closed. The host never redirects a visitor to a bucket.
- A replacement uses a new version. The public path stays the same unless the file extension changes. The old version is queued for deletion in the database transaction. An archive hides the original and all variants. A restore uses the same bytes. Permanent deletion queues their removal.
- To use local storage for new records, set `:media_provider` to `"local"`. Keep the S3 plugin, credentials, bucket and prefix in place. Existing S3 rows still use S3 for reads, replacement and deletion. Do not drop the columns or switch back to an older Core while those rows exist.
- Back up the database and objects together. Review failed Oban jobs. A process exit between a successful PUT and a database commit can leave an unreferenced private object.

## Check it

In the Core checkout, run `mix test test/mishka_cms_core/runtime/media/provider_test.exs`. The tests register a private store with Mishka Installer and need no S3 account.

For the optional service test, use a disposable private bucket. Add the two dependencies above to a local Core checkout for the test, run `mix deps.get`, then set `MISHKA_TEST_S3_BUCKET`, `MISHKA_TEST_S3_ENDPOINT`, `MISHKA_TEST_S3_REGION`, `MISHKA_TEST_S3_ACCESS_KEY_ID` and `MISHKA_TEST_S3_SECRET_ACCESS_KEY`. Run `mix test test/mishka_cms_core/runtime/media/s3_test.exs`. Each run uses its own random prefix. Check the bucket for leftover test objects if a run is interrupted.
