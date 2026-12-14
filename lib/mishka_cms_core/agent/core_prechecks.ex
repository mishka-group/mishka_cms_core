# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.CorePrechecks do
  @moduledoc """
  The core's own answers on `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`): what its actions
  certainly refuse an agent, said before a person is asked to approve the call. Registered in
  `MishkaCmsCore.Application`.

    * `SiteSetting :put` and `:master_put`: a save whose `values` set a secret, which an agent
      never sets (`MishkaCmsCore.Runtime.Resources.Actions.SiteSettings`), or name a key no
      setting declares, which refuses the whole save; named by its key.
    * `SiteSetting :reset` and `:master_reset`: a reset whose `keys` hold a secret, which only
      `clear_secret` clears and an agent never does, or a key no setting declares.
    * `SiteSetting :clear_secret` and `:master_clear_secret`: always, as an agent never clears a
      secret.
    * `Media :upload_from_url` and `:master_upload_from_url`: an address the download would refuse
      before it connects (`MishkaCmsCore.Runtime.SafeFetch.check/2`): not https, or in a private
      network. The download checks it again when it runs.

  No query: a setting's definition is read from memory; the address check resolves the host once,
  as the download would.
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.{Media, SafeFetch, SiteSetting}
  alias MishkaCmsCore.Settings

  @puts [:put, :master_put]
  @resets [:reset, :master_reset]
  @clears [:clear_secret, :master_clear_secret]
  @downloads [:upload_from_url, :master_upload_from_url]

  @impl true
  def call(%{resource: resource, action: action, input: input, refused: nil} = data),
    do: {:reply, %{data | refused: refused(resource, action, input)}}

  def call(data), do: {:reply, data}

  defp refused(SiteSetting, action, input) when action in @puts,
    do: input |> given(:values) |> keys() |> refused_key()

  defp refused(SiteSetting, action, input) when action in @resets,
    do: input |> given(:keys) |> keys() |> refused_key()

  defp refused(SiteSetting, action, input) when action in @clears do
    case given(input, :key) do
      key when is_binary(key) -> person_only(key)
      _none -> nil
    end
  end

  defp refused(Media, action, input) when action in @downloads do
    with url when is_binary(url) <- given(input, :url),
         {:error, sentence} <- SafeFetch.check(url) do
      sentence
    else
      _fine_or_none -> nil
    end
  end

  defp refused(_resource, _action, _input), do: nil

  defp given(%{} = input, key), do: Map.get(input, key) || Map.get(input, Atom.to_string(key))
  defp given(_input, _key), do: nil

  defp keys(%{} = values), do: values |> Map.keys() |> keys()
  defp keys(keys) when is_list(keys), do: Enum.map(keys, &to_string/1)
  defp keys(_none), do: []

  defp refused_key(keys), do: Enum.find_value(keys, &refused_key(&1, Settings.definition(&1)))

  defp refused_key(key, nil), do: key <> " " <> dgettext("errors", "is not a setting")
  defp refused_key(key, %{type: :secret}), do: person_only(key)
  defp refused_key(_key, _definition), do: nil

  defp person_only(key),
    do:
      key <>
        " " <>
        dgettext("errors", "is a secret an agent never sets: ask a person to set it in the admin")
end
