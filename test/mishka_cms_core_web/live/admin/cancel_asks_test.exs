# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.Live.Admin.CancelAsksTest do
  @moduledoc """
  A form whose Cancel asks (`MishkaCmsCoreWeb.Live.Admin.CancelAsks`) has the `on_cancel` hook too:
  gervaz tells the page of a Cancel only where the hook is, and an edit without it opens again.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCoreWeb.Live.Admin.CancelAsks
  alias MishkaGervaz.Resource.Info.Form, as: FormInfo

  @asking for domain <- [MishkaCmsCore.Accounts, MishkaCmsCore.Runtime],
              resource <- Ash.Domain.Info.resources(domain),
              match?(%{module: CancelAsks}, FormInfo.events(resource)),
              do: resource

  test "every form of the core that asks tells its page of a Cancel" do
    assert MishkaCmsCore.Runtime.Media in @asking

    assert [] = Enum.reject(@asking, &is_function(FormInfo.hooks(&1)[:on_cancel]))
  end
end
