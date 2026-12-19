# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.Changes.SendPasswordLink do
  @moduledoc """
  Emails a new account with no password the link that sets its first one, once the account is
  written: the password strategy's own reset token and sender
  (`MishkaCmsCore.Accounts.User.Senders.SendPasswordResetEmail`), as a "Forgot password" request
  sends it, so the account's owner chooses the password and nobody else ever holds it. Using the
  link confirms the address (`reset_password_with_token` is an auto-confirm action), so the
  account is not sent the confirmation email as well (`SendNewUserConfirmationEmail` reads the
  `password_link: true` this change puts on the changeset's context).

      create :invite do
        accept [:email, :name]
        change MishkaCmsCore.Accounts.Changes.SendPasswordLink
      end
  """
  use Ash.Resource.Change

  alias AshAuthentication.{Info, Strategy.Password}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.set_context(%{password_link: true})
    |> Ash.Changeset.after_action(&send_link/2)
  end

  defp send_link(changeset, user) do
    strategy = Info.strategy!(user.__struct__, :password)
    {sender, send_opts} = strategy.resettable.sender

    with {:ok, token} <- Password.reset_token_for(strategy, user),
         :ok <-
           sender.send(
             user,
             token,
             send_opts
             |> Keyword.put(:tenant, user.site_id)
             |> Keyword.put(:context, changeset.context)
           ) do
      {:ok, user}
    end
  end
end
