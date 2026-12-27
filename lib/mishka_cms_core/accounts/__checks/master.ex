# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.Checks.Master do
  @moduledoc """
  True for a master, also for one with a site picked in the admin top bar, who works as that site's
  admin (`MishkaCmsCore.Accounts.AdminSite.master?/1`). For what is a master's to do and belongs to
  one site: `actor_attribute_equals(:site_id, nil)` takes such a master for somebody of the site.

  It says who acts, not where: put it beside the policy that keeps an actor to its own site.

      policy action_type([:create, :update, :destroy]) do
        authorize_if MishkaCmsCore.Accounts.Checks.Master
      end
  """
  use Ash.Policy.SimpleCheck

  alias MishkaCmsCore.Accounts.AdminSite

  @impl Ash.Policy.Check
  def describe(_opts), do: "The actor is a master"

  @impl Ash.Policy.SimpleCheck
  def match?(actor, _context, _opts), do: AdminSite.master?(actor)
end
