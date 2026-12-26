# TODO

- The `:date_range` filter of a table (Created at, the activity log's dates) counts a day from midnight in UTC, not on the site's clock ([#255](https://github.com/mishka-group/mishka_cms_core/issues/255)): it is gervaz's, which needs a hook for the zone as it has `:date_formatter` for the words.
- A `:datetime` field of a gervaz form (Blog's schedule) takes its time in UTC while every page tells it on the site's clock, on a site that picked a zone ([#255](https://github.com/mishka-group/mishka_cms_core/issues/255)): the field needs the same hook.
- A person's own choice of the clock ("Show times in: the site's zone / my own"), after [#255](https://github.com/mishka-group/mishka_cms_core/issues/255).
- Media S3: AshStorage's S3 client follows redirects; when it accepts request options or refuses redirects, set it to refuse them (`MishkaCmsCore.Runtime.Media.Providers.S3`).
- [ ] The shared checks of [my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup) (its Credo checks, the policy check, a Spark DSL check, `deps.unlock --check-unused`, the usage-rules links, recon and erlfmt as dependencies) are not here yet; then `docs/guardrails.md` gets their rows.
