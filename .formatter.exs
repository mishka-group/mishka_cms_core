# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

spark_locals_without_parens = [
  action: 1,
  action: 2,
  autosave: 1,
  canvas: 1,
  container_component: 1,
  container_width: 1,
  containers: 1,
  default_options: 1,
  document: 1,
  edge_colours: 1,
  edge_label_component: 1,
  edges_join: 1,
  editing: 1,
  entries: 1,
  features: 1,
  hold_idle: 1,
  icon: 1,
  key: 1,
  label: 1,
  library_width: 1,
  minimap: 1,
  narrow_notice: 1,
  node_component: 1,
  permissions: 1,
  persists: 1,
  primary: 1,
  render: 1,
  run: 1,
  selection: 1,
  selection_params: 1,
  shown: 1,
  tab: 1,
  tab: 2,
  views: 1,
  window: 1,
  zoom: 1
]

[
  import_deps: [
    :ash_paper_trail,
    :ash_archival,
    :ash_authentication_phoenix,
    :ash_authentication,
    :ash_postgres,
    :ash_json_api,
    :ash_phoenix,
    :ash_rate_limiter,
    :ash,
    :reactor,
    :oban,
    :mishka_gervaz,
    :guarded_struct,
    :ecto,
    :ecto_sql,
    :phoenix
  ],
  subdirectories: ["priv/*/migrations"],
  locals_without_parens: spark_locals_without_parens,
  export: [locals_without_parens: spark_locals_without_parens],
  plugins: [Spark.Formatter, Phoenix.LiveView.HTMLFormatter],
  inputs: [
    "{mix,.formatter}.exs",
    "{config,lib,test}/**/*.{heex,ex,exs}",
    "priv/*/seeds.exs",
    "priv/*/ash_test_generator.ex",
    "priv/*/entry_dev_test_seeds.ex"
  ]
]
