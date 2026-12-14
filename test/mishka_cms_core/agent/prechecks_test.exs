# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.PrechecksTest do
  @moduledoc """
  The `"agent:prechecks"` event (`MishkaCmsCore.Agent.Prechecks`) and the core's own answers on it
  (`MishkaCmsCore.Agent.CorePrechecks`): a call the action certainly refuses for an agent is
  refused before anyone is asked to approve it, with the action's own sentence, and any other
  call passes. The prechecks read and write nothing.
  """
  # The settings' definitions are the node's, loaded and put back around each test.
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Agent.{CorePrechecks, Prechecks}
  alias MishkaCmsCore.Runtime.{Media, SiteSetting}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @secret_key "mailer.resend.api_key"

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()
    :ok
  end

  test "the core supervises its plugin" do
    assert CorePrechecks in MishkaCmsCore.Application.plugins()
    assert Prechecks.event() == "agent:prechecks"
  end

  test "a save that sets a secret is refused by its key, a site's and a master's, with text or atom keys" do
    for action <- [:put, :master_put],
        input <- [
          %{"values" => %{@secret_key => "re_123", "mailer.provider" => "Mine"}},
          %{values: %{@secret_key => "re_123"}}
        ] do
      assert {:refused, sentence} =
               Prechecks.check(%{resource: SiteSetting, action: action, input: input})

      assert sentence =~ @secret_key and sentence =~ "a person"
    end
  end

  test "a save of no secret passes, and so does one with no values" do
    assert :ok =
             Prechecks.check(%{
               resource: SiteSetting,
               action: :put,
               input: %{"values" => %{"mailer.provider" => "Mine"}}
             })

    assert :ok = Prechecks.check(%{resource: SiteSetting, action: :put, input: %{}})

    assert :ok =
             Prechecks.check(%{
               resource: SiteSetting,
               action: :put,
               input: %{"values" => "not a map"}
             })
  end

  test "putting a secret back to its default is refused by its key, a site's and a master's" do
    for action <- [:reset, :master_reset],
        input <- [%{"keys" => ["mailer.provider", @secret_key]}, %{keys: [@secret_key]}] do
      assert {:refused, sentence} =
               Prechecks.check(%{resource: SiteSetting, action: action, input: input})

      assert sentence =~ @secret_key and sentence =~ "a person"
    end
  end

  test "a save or a reset naming a key no setting declares is refused by that key" do
    for {action, input} <- [
          put: %{"values" => %{"mailer.provider" => "Mine", "no.such.key" => 1}},
          master_put: %{values: %{"no.such.key" => 1}},
          reset: %{"keys" => ["mailer.provider", "no.such.key"]},
          master_reset: %{keys: ["no.such.key"]}
        ] do
      assert {:refused, sentence} =
               Prechecks.check(%{resource: SiteSetting, action: action, input: input})

      assert sentence =~ "no.such.key" and sentence =~ "is not a setting", "#{action}"
    end
  end

  test "a reset of settings that are not secrets passes, and so does one with no keys" do
    for input <- [%{"keys" => ["mailer.provider"]}, %{}, %{"keys" => "mailer.provider"}],
        do: assert(:ok = Prechecks.check(%{resource: SiteSetting, action: :reset, input: input}))
  end

  test "clearing a secret is always a person's" do
    for action <- [:clear_secret, :master_clear_secret] do
      assert {:refused, sentence} =
               Prechecks.check(%{
                 resource: SiteSetting,
                 action: action,
                 input: %{"key" => @secret_key}
               })

      assert sentence =~ @secret_key
    end
  end

  test "a download from an address in a private network is refused, a site's and a master's" do
    for action <- [:upload_from_url, :master_upload_from_url],
        url <- ["https://127.0.0.1/a.png", "https://10.0.0.8/a.png", "http://example.com/a.png"],
        do:
          assert(
            {:refused, _sentence} =
              Prechecks.check(%{resource: Media, action: action, input: %{"url" => url}})
          )
  end

  test "a download with no address is left to the action, and another action passes" do
    assert :ok = Prechecks.check(%{resource: Media, action: :upload_from_url, input: %{}})

    assert :ok =
             Prechecks.check(%{
               resource: SiteSetting,
               action: :read,
               input: %{"values" => %{@secret_key => "x"}}
             })
  end
end
