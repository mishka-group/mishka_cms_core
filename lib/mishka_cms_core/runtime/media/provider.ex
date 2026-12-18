# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Provider do
  @moduledoc """
  A media store registers on `media:providers` through Mishka Installer. A host selects the
  provider for new uploads with `config :mishka_cms_core, :media_provider, "local"`.

  The server supplies the key, relative to the store, and the path of an inspected file.
  A missing object answers `{:error, :not_found}` on read and `:ok` on delete. Other failures
  answer `{:error, reason}` without credentials or a response body. Ranges include both ends.
  Providers must keep objects private. Public addresses and permissions belong to the CMS.
  """
  alias MishkaCmsCore.ProviderRegistry

  @event "media:providers"

  @callback id() :: String.t()
  @callback put(String.t(), Path.t(), String.t()) :: :ok | {:error, term()}
  @callback head(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  @callback stream(String.t(), keyword()) :: {:ok, Enumerable.t()} | {:error, term()}
  @callback delete(String.t()) :: :ok | {:error, term()}

  @spec default() :: String.t()
  def default, do: Application.get_env(:mishka_cms_core, :media_provider, "local")

  @spec fetch(String.t()) :: {:ok, module()} | {:error, :unknown_provider | :cannot_run}
  def fetch(id), do: ProviderRegistry.fetch(@event, __MODULE__, id)
end
