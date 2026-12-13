# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.ActionsCaseTest do
  @moduledoc """
  `MishkaCmsCore.Test.AgentActionsCase` as an extension's suite uses it, on the test shop's plugin.
  """
  use MishkaCmsCore.Test.AgentActionsCase, plugin: MishkaCmsCore.Test.Plugins.AgentActions
end
