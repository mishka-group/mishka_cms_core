# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.AccountSaveGate do
  @moduledoc """
  Test plugin for `cms_core:user:before_save`: reports each write it hears to the
  `:__plugin_hook_probe__` process, and refuses a password for an address that starts with `keyless`.
  """
  use MishkaInstaller.Event.Hook, event: "cms_core:user:before_save"

  @impl true
  def call(changeset, meta) do
    if pid = Process.whereis(:__plugin_hook_probe__),
      do: send(pid, {:account_before_save, changeset.action.name, meta})

    email = changeset |> Ash.Changeset.get_attribute(:email) |> to_string()

    case String.starts_with?(email, "keyless") and password?(changeset) do
      true ->
        refused = [field: :password, message: "This account never signs in with a password."]
        {:reply, :halt, Ash.Changeset.add_error(changeset, refused)}

      false ->
        {:reply, changeset}
    end
  end

  defp password?(changeset),
    do:
      is_binary(Ash.Changeset.get_argument(changeset, :password)) or
        Ash.Changeset.changing_attribute?(changeset, :hashed_password)
end
