# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Checks.WritesSource do
  @moduledoc """
  A policy check for a generic action: the actor holds what writing the runtime type one of the
  action's arguments names takes, its own dashboard section or `admin:dashboard:code`
  (`MishkaCmsCore.Runtime.Helpers.writers/1`), or that type's API name. Asked within the actor's own
  site, as every `MishkaCmsCore.Accounts.Checks.AccessPermissions` check is.

      policy action(:compile) do
        authorize_if {MishkaCmsCore.Runtime.Resources.Checks.WritesSource, argument: :source}
      end

  ## Options

    * `:argument` — the argument holding the type (`:page`, `"layout"`, ...). Required.
  """
  use Ash.Policy.SimpleCheck

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Helpers

  @impl Ash.Policy.Check
  def describe(opts), do: "actor writes the runtime type its #{opts[:argument]} names"

  @impl Ash.Policy.SimpleCheck
  def match?(actor, %{subject: %Ash.ActionInput{arguments: arguments}} = context, opts) do
    case Map.get(arguments, opts[:argument]) do
      nil ->
        false

      source ->
        type = to_string(source)
        names = ["admin:api:runtime:" <> type | Helpers.writers(type)]

        Helpers.writers(type) != [] and
          AccessPermissions.match?(actor, context, permissions: names)
    end
  end

  def match?(_actor, _context, _opts), do: false
end
