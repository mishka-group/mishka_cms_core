# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.MixProject do
  use Mix.Project

  @version "0.0.9"
  @source_url "https://github.com/mishka-group/mishka_cms_core"

  def project do
    [
      app: :mishka_cms_core,
      name: "Mishka CMS Core",
      version: @version,
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      consolidate_protocols: Mix.env() != :dev,
      aliases: aliases(),
      elixirc_paths: elixirc_paths(Mix.env()),
      description: description(),
      package: package(),
      homepage_url: "https://mishka.tools/cms",
      source_url: @source_url,
      docs: [
        main: "readme",
        source_ref: "v#{@version}",
        extras: [
          "README.md",
          "guides/agent-receipts.md",
          "guides/media-storage.md",
          "documentation/dsls/DSL-MishkaCmsCore.Builder.Kind.md",
          "documentation/dsls/DSL-MishkaCmsCoreWeb.TableTemplate.md",
          LICENSE: [title: "License"]
        ],
        source_url: @source_url
      ],
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit, :credence],
        ignore_warnings: ".dialyzer_ignore.exs"
      ]
    ]
  end

  defp description do
    "The engine of Mishka CMS: a multi-tenant runtime, accounts and an admin dashboard for Elixir and Phoenix LiveView."
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      maintainers: ["Shahryar Tavakkoli"],
      files:
        ~w(lib assets/js package.json priv/admin_assets priv/cms_ui_kits/authoring priv/dev_seed_media priv/gettext priv/install priv/share_card .formatter.exs mix.exs LICENSE README*),
      links: %{
        "Mishka CMS" => "https://mishka.tools/cms",
        "Official document" => "https://mishka.tools/cms/docs",
        "GitHub" => @source_url,
        "Sponsor" => "https://github.com/sponsors/mishka-group",
        "Contributors" => "#{@source_url}/graphs/contributors"
      }
    ]
  end

  def cli, do: [preferred_envs: [ci: :test, "mishka_cms_core.credence": :test]]

  def application do
    [
      extra_applications: [:logger],
      mod: {MishkaCmsCore.Application, []}
    ]
  end

  defp deps do
    [
      {:decimal, "~> 3.2 and >= 3.2.1"},
      # TODO: drop override after ash_authentication allows bcrypt_elixir ~> 4.0
      {:bcrypt_elixir, "~> 4.0", override: true},
      {:sourceror, "~> 1.13 and >= 1.13.1", only: [:dev, :test]},
      {:open_api_spex, "~> 3.22 and >= 3.22.4"},
      {:ash_paper_trail, "~> 0.8.1"},
      {:ash_archival, "~> 2.0 and >= 2.0.5"},
      {:ash_authentication_phoenix, "~> 3.0.0-rc.12"},
      {:ash_authentication, "~> 5.0.0-rc.22"},
      {:eqrcode, "~> 0.3.0"},
      {:ash_postgres, "~> 2.16"},
      {:ash_json_api, "~> 1.8"},
      {:ash_phoenix, "~> 2.3 and >= 2.3.27"},
      {:phoenix_live_view, "~> 1.2 and >= 1.2.18"},
      {:ash_rate_limiter, "~> 2.0 and >= 2.0.1"},
      {:hammer, "~> 7.6 and >= 7.6.1"},
      {:remote_ip, "~> 1.3"},
      {:ash, "~> 3.42 and >= 3.42.1"},
      # TODO: drop override after igniter_css/igniter_js release with igniter ~> 0.9
      {:igniter, "~> 0.9", only: [:dev, :test], override: true},
      {:oban, "~> 2.24 and >= 2.24.3"},
      {:lazy_html, "~> 0.1.17", only: :test},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1,
       only: [:dev, :test]},
      {:swoosh, "~> 1.31 and >= 1.31.1"},
      {:req, "~> 0.7.5"},
      {:finch, "~> 0.25.0"},
      {:telemetry, "~> 1.4 and >= 1.4.3"},
      {:telemetry_metrics, "~> 1.2"},
      {:telemetry_poller, "~> 1.3"},
      {:esbuild, "~> 0.10.1"},
      {:tailwind, "~> 0.5.2"},
      {:igniter_js, "~> 0.5.2"},
      {:igniter_css, "~> 1.1 and >= 1.1.2"},
      {:ex_brotli, "~> 0.6.0"},
      {:sitemapper, "~> 0.10.0"},
      {:picosat_elixir, "~> 0.2.3"},
      mishka_dep(:mishka_installer, "~> 0.1.19"),
      {:guarded_struct, "~> 0.1.12"},
      {:html_sanitize_ex, "~> 1.5 and >= 1.5.6"},
      {:mochiweb, "~> 3.6 and >= 3.6.1"},
      {:image, "~> 1.3"},
      {:vix, "~> 0.46.0"},
      {:localize, "~> 1.14 and >= 1.14.3"},
      {:localize_web, "~> 1.8"},
      {:unicode_idna, "~> 0.3"},
      {:tz, "~> 0.28.4"},
      mishka_dep(:mishka_gervaz, "~> 0.0.15"),
      mishka_dep(:mishka_slug, "~> 0.0.5"),
      {:credo, "~> 1.7 and >= 1.7.19", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.20.0", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1 and >= 2.1.5", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7.1", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false},
      {:ex_dna, "~> 1.6", only: [:dev, :test], runtime: false},
      {:credence, "~> 0.8.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4 and >= 1.4.9", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40.5", only: :dev, runtime: false}
    ]
  end

  defp mishka_dep(name, requirement) do
    sibling? =
      File.dir?(Path.expand("../#{name}/.git", __DIR__)) and
        not Enum.any?(System.argv(), &String.starts_with?(&1, "hex."))

    case sibling? do
      true -> {name, path: "../#{name}"}
      false -> {name, requirement}
    end
  end

  defp aliases do
    [
      test: ["ash.setup --quiet", "test"],
      setup: "ash.setup",
      ci: [
        "hex.audit",
        "compile --warnings-as-errors",
        "format --check-formatted",
        "credo --strict",
        "mishka_cms_core.credence",
        "sobelow --config",
        "deps.audit",
        "dialyzer",
        "ex_dna --max-clones 91",
        "test"
      ]
    ]
  end

  defp elixirc_paths(:test),
    do: elixirc_paths(:dev) ++ ["test/support"]

  defp elixirc_paths(_),
    do: ["lib"]
end
