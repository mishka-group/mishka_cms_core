# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanelTest do
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel

  @state %{
    app: :mishka_blog,
    noun: "blog",
    site_id: nil,
    report: nil,
    message: nil,
    showing: true
  }

  describe "installed/3" do
    test "a clean run opened from the badge gives the dashboard back, with the report kept" do
      report = %{permissions: [{"a", "b"}], components: [], pages: [%{}], snippets: []}

      state = ExtensionInstallerPanel.installed(@state, "site", report)

      assert %{site_id: "site", report: ^report, showing: false} = state
      assert state.message =~ "Added"
    end

    test "a run that renamed or left a page alone keeps the installer open on its report" do
      for key <- [:renamed_pages, :skipped_pages] do
        page = %{path: "/store", name: "Store", fields: [path: "/store"]}
        report = Map.put(%{permissions: [], components: [], pages: []}, key, [page])

        assert %{showing: true, report: ^report} =
                 ExtensionInstallerPanel.installed(@state, "site", report)
      end
    end

    test "a first run, never pinned open, ends on the dashboard too" do
      state = ExtensionInstallerPanel.installed(%{@state | showing: nil}, "site", %{pages: []})

      assert state.showing == false
    end
  end
end
