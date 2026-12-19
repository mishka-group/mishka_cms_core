# TODO

- Media S3: AshStorage's S3 client follows redirects. Once it accepts request options or refuses redirects, drop the master-only rule on a site's **Endpoint** (`written_by: :master` in `MishkaCmsCore.Runtime.Media.Providers.S3`) if wanted.
