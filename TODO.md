# TODO

- A person's own choice of the clock ("Show times in: the site's zone / my own"), after [#255](https://github.com/mishka-group/mishka_cms_core/issues/255).
- Media S3: AshStorage's S3 client follows redirects; when it accepts request options or refuses redirects, set it to refuse them (`MishkaCmsCore.Runtime.Media.Providers.S3`).
- [ ] The shared checks of [my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup) (its Credo checks, the policy check, a Spark DSL check, `deps.unlock --check-unused`, the usage-rules links, recon and erlfmt as dependencies) are not here yet; then `docs/guardrails.md` gets their rows.
- The preview window of a page, layout, component, error page, stylesheet and JS hook closes with what was typed in its Configuration tab or its code and asks nothing (`PreviewHelpers`, `RuntimePreviewModal`); the site's and the translation's windows ask (`MishkaCmsCoreWeb.Live.Admin.Windows`).
- In the head code window, unfolding another entry's row, or folding the open one by its caret or its Close, drops what was typed in that row's form and asks nothing, and after a fold the window still asks as it closes: the table unfolds and folds rows by itself, and tells the page of the first only (`mishka_gervaz`).
