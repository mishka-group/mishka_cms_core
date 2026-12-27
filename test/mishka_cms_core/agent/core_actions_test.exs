# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.CoreActionsTest do
  @moduledoc """
  The core's own `"agent:actions"` plugin, `MishkaCmsCore.Agent.CoreActions`: every action of its
  five domains is declared or skipped with a reason, each with a description of its own, and the
  secrets of an account never reach an agent.
  """
  use MishkaCmsCore.Test.AgentActionsCase,
    plugin: MishkaCmsCore.Agent.CoreActions,
    summaries: :required

  alias MishkaCmsCore.Agent.{Actions, CoreActions}

  defp served, do: Map.new(Actions.actions(CoreActions), &{&1.name, &1})

  test "the core supervises its plugin" do
    assert CoreActions in MishkaCmsCore.Application.plugins()
  end

  test "every domain is named by its own prefix, the activity domain as activity" do
    prefixes = served() |> Map.keys() |> MapSet.new(&(&1 |> String.split(":") |> hd()))
    assert prefixes == MapSet.new(~w(runtime accounts notify mail activity))
    assert Map.has_key?(served(), "activity:activity_entry:read")
  end

  test "no token, recovery code, password, two-step secret or raw setting reaches an agent" do
    names = Map.keys(served())

    for prefix <-
          ~w(accounts:token: accounts:recovery_code: accounts:user_identity: runtime:setting:),
        do: refute(Enum.any?(names, &String.starts_with?(&1, prefix)), prefix)

    for action <- ~w(change_password set_password reset_password_with_token setup_with_totp
                     verify_with_totp generate_recovery_codes sign_in_with_password),
        do: refute(Map.has_key?(served(), "accounts:user:" <> action), action)
  end

  test "the paper trail's history and the system's reads across every site are left out" do
    names = Map.keys(served())
    refute Enum.any?(names, &String.contains?(&1, "_version:"))
    refute Enum.any?(names, &String.ends_with?(&1, [":read_any", ":get_any", ":by_token"]))
  end

  test "what removes for good or changes a sign-in waits for a person, a site's removal for good a master's alone" do
    rules = Map.new(served(), fn {name, map} -> {name, map.rule} end)

    assert %{rule: :person, open_to: :master} =
             served()["runtime:site:permanent_destroy"]

    assert rules["runtime:site:destroy"] == :person
    assert rules["runtime:page:permanent_destroy"] == :person
    assert rules["accounts:user:destroy"] == :person
    assert rules["accounts:user:turn_off_totp"] == :person
    assert rules["runtime:page:destroy"] == :ask
    assert rules["runtime:page_draft:publish"] == :ask
    assert rules["accounts:user_permission:create"] == :ask

    for action <- ~w(create update destroy),
        do: assert(rules["accounts:permission:" <> action] == :ask, action)

    assert rules["runtime:page:read"] == nil
  end

  test "what visitors see asks first, what they do not see yet runs alone" do
    maps = served()

    for record <- ~w(page layout component error_page js_hook stylesheet redirect) do
      for action <- ~w(create update),
          do:
            assert(
              %{rule: :ask, rule_when: %{active: [true]}} = maps["runtime:#{record}:#{action}"],
              record
            )

      assert %{rule_on: %{active: [true]}} = maps["runtime:#{record}:update"], record

      assert %{rule: :ask, rule_when: nil, rule_on: nil} = maps["runtime:#{record}:unarchive"],
             record
    end

    for name <- ~w(runtime:media:update runtime:media:unarchive runtime:site:update
                   runtime:site:activate runtime:page_draft:publish),
        do: assert(%{rule: :ask, rule_when: nil} = maps[name], name)

    for name <- ~w(runtime:page_draft:create runtime:page_draft:update runtime:layout_draft:create
                   runtime:layout_draft:update runtime:error_page_draft:update),
        do: assert(%{rule: nil} = maps[name], name)

    for draft <- ~w(page_draft layout_draft error_page_draft) do
      assert %{alone: true} = maps["runtime:#{draft}:update"], draft
      assert %{alone: false, rule: :ask} = maps["runtime:#{draft}:publish"], draft
    end
  end

  test "the settings page's, the translation page's and the preview's work are a site's own, with a twin" do
    maps = served()

    for name <- ~w(runtime:site_setting:put runtime:site_setting:read runtime:translation:sync
                   runtime:translation:add_language runtime:runtime_artifact:status
                   runtime:runtime_artifact:compile runtime:site_setting:languages
                   runtime:site_setting:put_languages runtime:site_setting:widget_settings
                   runtime:site_setting:put_widget_settings runtime:media:upload_from_url) do
      assert %{open_to: :staff, master_action: master} = maps[name], name
      assert "master_" <> _stem = Atom.to_string(master)
    end

    assert maps["runtime:site_setting:put"].rule == :ask
    assert maps["runtime:site_setting:put_languages"].rule == :ask
    assert maps["runtime:site_setting:put_widget_settings"].rule == nil
    assert maps["runtime:media:upload_from_url"].rule == :ask
    assert maps["runtime:site_setting:send_test_email"].rule == :ask
    assert maps["runtime:translation:purge_unused"].rule == :ask
  end

  test "a site user reaches the log, a record's story, the grants, the permissions and their own site" do
    maps = served()

    for name <-
          ~w(activity:activity_entry:read activity:record_entry:read
                   accounts:user_permission:read accounts:permission:tenant_read
                   accounts:permission:tenant_get runtime:site:tenant_read runtime:site:tenant_get),
        do: assert(%{open_to: :staff} = maps[name], name)

    for name <- ~w(accounts:permission:create accounts:user_permission:create runtime:site:update),
        do: assert(%{open_to: :master} = maps[name], name)
  end

  test "a generic action that only reads is served as a read, one that writes or calls out is not" do
    maps = served()

    for name <- ~w(runtime:site_setting:read runtime:site_setting:languages
                   runtime:site_setting:widget_settings runtime:runtime_artifact:status
                   runtime:ui_kit:kits runtime:ui_kit:plan runtime:page:preview_version
                   runtime:media:preview_version accounts:user:me runtime:site:health
                   runtime:doctor_check:checks activity:activity_entry:counts),
        do: assert(%{type: :read} = maps[name], name)

    for name <- ~w(runtime:site_setting:put runtime:site_setting:test_captcha
                   runtime:runtime_artifact:compile runtime:page:restore_version_api),
        do: assert(%{type: :action} = maps[name], name)

    assert %{rule: :person} = maps["runtime:site_setting:test_captcha"]
  end
end
