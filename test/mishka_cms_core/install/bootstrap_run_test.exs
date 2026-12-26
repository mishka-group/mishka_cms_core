# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Install.BootstrapRunTest do
  @moduledoc """
  The production install is a run of the same `installer:seed` event the dev seeds run
  (`MishkaCmsCore.Install.SeedsTest`): the core's production parts with the forms' answers, then
  each chosen production part of every other plugin, on the site the core made.

  `MishkaCmsCore.Install.Bootstrap.run/2` is a whole install, seconds of writes and compiles, so it
  runs once, in `setup_all` (`module_sandbox/0`), with a probe plugin that keeps every payload it is
  handed; the tests read what it did.

  `async: false`: the plugin, the installed flag and the media folder are the node's.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Install.{Bootstrap, Seeds}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCore.Test.Plugins.SeedProbe

  @probe_parts [
    %{
      id: "pages",
      label: "Probe pages",
      summary: "Probe pages",
      envs: [:dev, :prod],
      default: true
    },
    %{id: "samples", label: "Probe samples", summary: "Probe records", envs: [:dev]},
    %{id: "locked", label: "Probe locked", envs: [:dev, :prod], required: true}
  ]

  @password "Password123!"

  setup_all do
    context = module_sandbox()

    # The registry a boot loads before the installer runs: which settings a site sets for itself.
    snapshot = SettingsState.snapshot()
    Settings.load_definitions()
    :persistent_term.erase(:mishka_installed)
    dir = Path.join(System.tmp_dir!(), "bootstrap_media_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      SettingsState.restore(snapshot)
      :persistent_term.erase(:mishka_installed)
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      File.rm_rf(dir)
    end)

    Installer.register!(SeedProbe, Seeds.event(), %{
      extension: :mishka_seed_probe,
      priority: 50,
      extra: @probe_parts
    })

    caller = self()

    params = %{
      email: "owner@example.com",
      password: @password,
      site_name: "My CMS",
      host: "example.com",
      time_zone: "Europe/Berlin",
      settings: %{"site.title" => "My CMS", "mailer.from" => "hello@example.com"},
      parts: %{"mishka_seed_probe" => ["pages", "samples"]},
      answers: %{"mishka_seed_probe" => %{"answer" => "42"}}
    }

    {:ok, install} = Bootstrap.run(params, &send(caller, {:progress, &1}))

    # The run is over and every message it sent is already in this process's mailbox.
    Map.merge(context, %{
      install: install,
      installed?: MishkaCmsCore.Install.installed?(),
      payloads: seeds(),
      phases: phases()
    })
  end

  test "a setting each site sets for itself is written on the new site, any other in Global", %{
    install: %{site: site}
  } do
    assert Settings.get_own("mailer.from", nil, site.id) == "hello@example.com"
    assert Settings.get("mailer.from") == nil
    assert Settings.get("site.title") == "My CMS"
  end

  test "the site starts on the clock of the browser it was installed from", %{
    install: %{site: site}
  } do
    assert Settings.get_own("site.time_zone", nil, site.id) == "Europe/Berlin"
    assert Settings.get("site.time_zone", "Etc/UTC") == "Etc/UTC"
  end

  test "runs a plugin's chosen production parts on the new site, never a dev-only one", %{
    install: %{site: site, user: user},
    payloads: payloads,
    phases: phases,
    installed?: installed?
  } do
    assert [%{part: "pages"} = payload, %{part: "locked"}] = payloads
    assert payload.site_id == site.id
    assert payload.env == :prod
    assert payload.parts == ["pages", "locked"]
    assert payload.answers == %{"answer" => "42"}
    assert Enum.map(payload.users, & &1.id) == [user.id]

    rows = phases |> Enum.filter(&(elem(&1, 1) == :done)) |> Enum.map(&elem(&1, 0))

    assert rows == [
             {"mishka_cms_core", "permissions"},
             {"mishka_cms_core", "master_user"},
             {"mishka_cms_core", "site"},
             {"mishka_cms_core", "languages"},
             {"mishka_cms_core", "settings"},
             {"mishka_cms_core", "components"},
             {"mishka_cms_core", "starter_content"},
             {"mishka_cms_core", "auth_pages"},
             {"mishka_seed_probe", "pages"},
             {"mishka_seed_probe", "locked"},
             {"mishka_cms_core", "compile"},
             {"mishka_cms_core", "finalize"}
           ]

    assert installed?
  end

  test "never hands a plugin the master password in the clear", %{payloads: payloads} do
    assert payloads != []
    for payload <- payloads, do: refute(inspect(payload) =~ @password)
  end

  test "lists the chosen parts, then the compile and the flag" do
    rows =
      %{"mishka_seed_probe" => []}
      |> Bootstrap.steps()
      |> Enum.map(&elem(&1, 0))

    assert {_, last} = Enum.split(rows, length(rows) - 3)

    assert last == [
             {"mishka_seed_probe", "locked"},
             {"mishka_cms_core", "compile"},
             {"mishka_cms_core", "finalize"}
           ]
  end

  # Every payload the probe was handed, in the order it was handed them.
  defp seeds do
    receive do
      {:seed, payload} -> [payload | seeds()]
    after
      0 -> []
    end
  end

  # The rows the run reported, in the order it reported them.
  defp phases do
    receive do
      {:progress, {row, status, _detail}} when status in [:running, :done] ->
        [{row, status} | phases()]

      {:progress, _log} ->
        phases()
    after
      0 -> []
    end
  end
end
