# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderKindPlugin do
  @moduledoc """
  Test plugin: adds an editor kind on `builder:kinds`, as an extension adds its workflow editor.
  """
  use MishkaInstaller.Event.Hook, event: "builder:kinds"

  @impl true
  def call(%{kinds: kinds} = payload),
    do: {:reply, %{payload | kinds: kinds ++ [MishkaCmsCore.Test.Builder.TestKind]}}

  def call(payload), do: {:reply, payload}
end
