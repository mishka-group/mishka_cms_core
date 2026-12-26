# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Accounts.SignedOut do
  @moduledoc """
  Tells plugins that an account was signed out everywhere, so one that keeps a sign-in of its own (an
  app's, an agent's) ends it too. The event is `"auth:account:signed_out"`, fired once for each time,
  after every token of the account is revoked, with nothing read back.

      defmodule MyExtension.Plugins.EndSignIns do
        use MishkaInstaller.Event.Hook, event: "auth:account:signed_out"

        def call(%{user_id: user_id} = payload) do
          MyExtension.SignIns.end_all(user_id)
          {:reply, payload}
        end
      end

  The payload is `%{user_id:, site_id:, reason:}`, `site_id` nil for a master, and never an address
  or a token. The `reason`:

  | `reason` | What signed the account out |
  |---|---|
  | `:password_changed` | the person changed their password |
  | `:first_password` | an account with no password set its first one |
  | `:password_reset` | the person set a new password by the emailed link |
  | `:set_by_admin` | somebody else set the password in the admin |
  | `:password_removed` | an account nobody confirmed lost its password to the owner of its address |
  | `:sign_in_closed` | the site closed sign-in and signs out whom it keeps out |

  The device a person changed or reset their password on stays signed in with a new token
  (`MishkaCmsCore.Accounts.Changes.LogOutEverywhereOnPasswordChange`). A plain sign-out ends one
  session and is not told here.
  """

  alias MishkaInstaller.Event.Hook

  @typedoc "What signed the account out, see the moduledoc."
  @type reason ::
          :password_changed
          | :first_password
          | :password_reset
          | :set_by_admin
          | :password_removed
          | :sign_in_closed

  @doc "Tells plugins that `user` was signed out everywhere because of `reason`."
  @spec tell(Ash.Resource.Record.t(), reason()) :: :ok
  def tell(user, reason) do
    Hook.call(
      "auth:account:signed_out",
      %{user_id: user.id, site_id: user.site_id, reason: reason},
      return: false
    )

    :ok
  end
end
