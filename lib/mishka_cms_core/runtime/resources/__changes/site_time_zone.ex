# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.SiteTimeZone do
  @moduledoc """
  Gives a new site its own `site.time_zone` setting: the zone in the action's `:time_zone` argument,
  which the site form fills with the one of the browser of the person who makes the site.

      create :create do
        argument :time_zone, :string
        change MishkaCmsCore.Runtime.Resources.Changes.SiteTimeZone
      end

  A name that is no time zone is refused on `:time_zone`, before the site is made. With none given the
  site follows the Global time zone. The setting is written after the transaction, as
  `MishkaCmsCore.Runtime.Resources.Changes.SiteTitleFromName` writes the title: a write that fails is
  logged and the site stays.
  """
  use Ash.Resource.Change

  require Logger

  alias Ash.Changeset
  alias MishkaCmsCore.Runtime.TimeZones
  alias MishkaCmsCore.Settings

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :time_zone) do
      zone when is_binary(zone) and zone != "" -> given(changeset, TimeZones.cast(zone))
      _none -> changeset
    end
  end

  defp given(changeset, {:ok, zone}),
    do: Changeset.after_transaction(changeset, &write_zone(&1, &2, zone))

  defp given(changeset, {:error, sentence}),
    do: Changeset.add_error(changeset, field: :time_zone, message: sentence)

  defp write_zone(_changeset, {:ok, %{id: site_id}} = result, zone) do
    case Settings.put(TimeZones.setting(), zone, site_id: site_id, category: "general") do
      {:ok, _zone} ->
        result

      {:error, reason} ->
        Logger.warning("[SiteTimeZone] no site.time_zone for #{site_id}: #{inspect(reason)}")
        result
    end
  end

  defp write_zone(_changeset, result, _zone), do: result
end
