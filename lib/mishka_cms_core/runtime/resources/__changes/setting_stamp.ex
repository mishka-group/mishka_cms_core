# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.SettingStamp do
  @moduledoc """
  Tells a setting somebody wrote from a default that was only seeded, by the row's two timestamps.

  `as: :seeded` gives both the same moment. `as: :written` puts `updated_at` after `created_at`,
  also on the write that makes the row, which would otherwise look seeded.

      create :master_seed do
        change {MishkaCmsCore.Runtime.Resources.Changes.SettingStamp, as: :seeded}
      end
  """
  use Ash.Resource.Change

  @impl true
  def init(opts) do
    if opts[:as] in [:seeded, :written],
      do: {:ok, opts},
      else: {:error, "as: must be :seeded or :written, got: #{inspect(opts[:as])}"}
  end

  @impl true
  def change(changeset, opts, _context) do
    now = DateTime.utc_now()

    Ash.Changeset.force_change_attributes(changeset, %{
      created_at: now,
      updated_at: updated_at(opts[:as], now)
    })
  end

  defp updated_at(:seeded, now), do: now
  defp updated_at(:written, now), do: DateTime.add(now, 1, :microsecond)
end
