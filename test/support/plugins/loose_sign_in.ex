# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.LooseSignIn do
  @moduledoc """
  A sign-in provider as an extension might ship it: it asks for the address of its own server beside
  its keys, keeps one key outside `auth.providers.`, and says any admin writes them all.
  """
  use MishkaCmsCore.Accounts.SignInProvider, id: "loose", label: "Loose"

  @address "auth.providers.loose.base_url"
  @outside "loose_extension.client_secret"

  @doc "Its setting keys, the switch the core makes for it left out."
  def keys, do: [@address, @outside]

  @impl true
  def oauth, do: %{assent: Assent.Strategy.OAuth2}

  @impl true
  def icon, do: %{color: "text-[#17161a]", path: "M0 0h24v24H0z"}

  @impl true
  def settings,
    do: [
      key(@address, "Address", written_by: :admin),
      key(@outside, :secret, "Client secret", written_by: :admin)
    ]

  @impl true
  def ready?(site_id), do: own(@address, site_id) != nil and secret?(@outside, site_id)

  @impl true
  def secret(_name, _site_id), do: :error
end
