# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Agent.CorePrechecks do
  @moduledoc """
  The core's own answers on `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`): what its actions
  certainly refuse an agent, said before a person is asked to approve the call. Registered in
  `MishkaCmsCore.Application`.

    * `SiteSetting :put` and `:master_put`: a save whose `values` set a secret, which an agent
      never sets (`MishkaCmsCore.Runtime.Resources.Actions.SiteSettings`), named by its key.
    * `SiteSetting :clear_secret` and `:master_clear_secret`: always, for the same reason.
    * `Media :upload_from_url` and `:master_upload_from_url`: an address the download would refuse
      before it connects (`MishkaCmsCore.Runtime.SafeFetch.check/2`): not https, or in a private
      network. The download checks it again when it runs.

  No query; the address check resolves the host once, as the download would.
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.{Media, SafeFetch, SiteSetting}
  alias MishkaCmsCore.Settings

  @puts [:put, :master_put]
  @clears [:clear_secret, :master_clear_secret]
  @downloads [:upload_from_url, :master_upload_from_url]

  @impl true
  def call(%{resource: resource, action: action, input: input, refused: nil} = data),
    do: {:reply, %{data | refused: refused(resource, action, input)}}

  def call(data), do: {:reply, data}

  defp refused(SiteSetting, action, input) when action in @puts,
    do: input |> given(:values) |> secret_of() |> person_only()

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

  defp secret_of(%{} = values),
    do: values |> Map.keys() |> Enum.map(&to_string/1) |> Enum.find(&secret?/1)

  defp secret_of(_none), do: nil

  defp secret?(key), do: match?(%{type: :secret}, Settings.definition(key))

  defp person_only(nil), do: nil

  defp person_only(key),
    do:
      key <>
        " " <>
        dgettext("errors", "is a secret an agent never sets: ask a person to set it in the admin")
end
