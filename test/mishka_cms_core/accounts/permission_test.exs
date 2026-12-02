# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.PermissionTest do
  @moduledoc """
  What a permission reads as where an admin picks or reads it: its description, or its name when
  the description is blank (`Permission.label/1`).
  """
  use ExUnit.Case, async: true

  doctest MishkaCmsCore.Accounts.Permission, only: [label: 1]
end
