# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.SecretShapesTest do
  @moduledoc """
  The `"agent:secret_shapes"` event (`MishkaCmsCore.Agent.SecretShapes`): an extension's own key
  lead is refused by `Redactor.scalar?/1` while its plugin runs, and kept again once it stops.
  """
  # The compiled event is the node's, so a plugin on it is registered for one test at a time.
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Agent.{Redactor, SecretShapes}
  alias MishkaCmsCore.Test.Installer
  alias MishkaInstaller.Event.Event

  doctest SecretShapes

  @key "probe_0123456789abcdef0123456789abcdef"

  defmodule ProbeShapes do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "agent:secret_shapes", initial: %{priority: 50}

    @impl true
    def call(%{leads: leads} = data), do: {:reply, %{data | leads: leads ++ ["probe_", "", :bad]}}
  end

  setup do
    SecretShapes.forget()
    on_exit(&SecretShapes.forget/0)
  end

  test "the event is named for plugins" do
    assert SecretShapes.event() == "agent:secret_shapes"
  end

  test "with no plugin only the built-in leads are in force" do
    assert "sk_" in SecretShapes.leads()
    assert "github_pat_" in SecretShapes.leads()
    refute "probe_" in SecretShapes.leads()
    assert Redactor.scalar?(@key)
  end

  test "a plugin's lead is refused while it runs and kept again after it stops" do
    assert Redactor.scalar?(@key)

    Installer.register!(ProbeShapes, SecretShapes.event())

    assert "probe_" in SecretShapes.leads()
    assert "sk_" in SecretShapes.leads()
    refute Redactor.scalar?(@key)
    assert Redactor.evidence(%{title: @key, status: :ok}) == %{status: :ok}
    assert Redactor.scalar?("blog:blog_post:read")

    assert {:ok, _} = Event.unregister(:name, ProbeShapes, false)

    refute "probe_" in SecretShapes.leads()
    assert Redactor.scalar?(@key)
  end

  test "a lead that is not a non-empty string is ignored" do
    Installer.register!(ProbeShapes, SecretShapes.event())

    assert Enum.all?(SecretShapes.leads(), &(is_binary(&1) and &1 != ""))
  end

  test "secret_shaped?/1 answers false for anything but a string" do
    refute SecretShapes.secret_shaped?(nil)
    refute SecretShapes.secret_shaped?(:sk_live)
    refute SecretShapes.secret_shaped?("")
  end
end
