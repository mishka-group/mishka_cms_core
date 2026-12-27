# TODO

- A person's own choice of the clock ("Show times in: the site's zone / my own"), after [#255](https://github.com/mishka-group/mishka_cms_core/issues/255).
- Media S3: AshStorage's S3 client follows redirects; when it accepts request options or refuses redirects, set it to refuse them (`MishkaCmsCore.Runtime.Media.Providers.S3`).
- [ ] The shared checks of [my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup) (its Credo checks, the policy check, a Spark DSL check, `deps.unlock --check-unused`, the usage-rules links, recon and erlfmt as dependencies) are not here yet; then `docs/guardrails.md` gets their rows.
- The window of a site's configuration, of a page's head code and of a translation close with what was typed in them and ask nothing; the lists whose form is in one window ask (`MishkaCmsCoreWeb.Live.Admin.Windows`, `Leave`).
