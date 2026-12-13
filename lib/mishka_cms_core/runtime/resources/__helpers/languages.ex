# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Helpers.Languages do
  @moduledoc """
  The languages an admin form's Language box or a table's Language filter offers, from the
  mishka_gervaz state it is read with (a form's or a table's).

  The languages come from the sites' settings (`MishkaCmsCore.Runtime.Languages.site/1`), never
  from the rows, so a site admin is never offered another site's languages. No query: the settings
  and the sites are read from their caches. An extension's resource uses it the same way:

      field :language, :combobox do
        options &MishkaCmsCore.Runtime.Resources.Helpers.Languages.options/1
      end
  """

  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.Translations

  @doc """
  The `{label, code}` options for `state`: the site's languages in the site's order for a site admin
  and for a master who picked a site in the top bar (`current_user.site_id`); for a master on All
  sites, the site a form holds (`field_values.site_id`), else every site's languages
  (`MishkaCmsCore.Runtime.Translations.languages/1`).

      options(%{current_user: %{site_id: site_id}})
      #=> [{"FR", "fr"}, {"EN", "en"}]
  """
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(%{current_user: %{site_id: site_id}}) when is_binary(site_id),
    do: labelled(Languages.site(site_id))

  def options(%{field_values: %{site_id: site_id}}) when is_binary(site_id) and site_id != "",
    do: site_options(site_id)

  def options(_every_site), do: labelled(Translations.languages(nil))

  # Gervaz's nil option of a site relation reads "__nil__": the form's site is no site yet.
  defp site_options("__nil__"), do: labelled(Translations.languages(nil))
  defp site_options(site_id), do: labelled(Languages.site(site_id))

  defp labelled(languages), do: Enum.map(languages, &{String.upcase(&1), &1})
end
