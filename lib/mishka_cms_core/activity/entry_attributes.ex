# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.EntryAttributes do
  @moduledoc """
  The attributes of one activity entry, shared by the two tables over the log: the whole log
  (`MishkaCmsCore.Activity.ActivityEntry`) and one record's story (`MishkaCmsCore.Activity.RecordEntry`).
  They mirror the entry shape of `MishkaCmsCore.Activity.Behaviours.Source`, so gervaz columns and
  filters bind by name and the stream gets a stable `:id`.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :resource_label, :string, public?: true
    attribute :action, :atom, public?: true
    attribute :severity, :atom, public?: true

    # The content-change tone (`:created`/`:updated`/`:destroyed`) the timeline tints a create/update/
    # destroy row by; `nil` on every other source, which the timeline then colours by `:severity`.
    attribute :tone, :atom, public?: true
    attribute :kind, :atom, public?: true
    attribute :inserted_at, :utc_datetime_usec, public?: true
    attribute :source_id, :string, public?: true
    attribute :site_id, :string, public?: true
    attribute :user_id, :string, public?: true
    attribute :message, :string, public?: true
    attribute :badge_label, :string, public?: true
    attribute :badge_tone, :atom, public?: true
    # Resolved in bulk by the manual read so the actor/site columns never hit the DB per row.
    attribute :actor_label, :string, public?: true
    attribute :site_label, :string, public?: true
    attribute :skip_reason, :string, public?: true

    # A job's worker, as Oban names it: what tells whose job it is (`Sources.Oban.owner_of/2`).
    attribute :worker, :string, public?: true

    # A path of the same site the message links to (an order's page); a source sets it when its
    # record has a page, and `from_entry/1` keeps only a local path (`Helpers.local_path/1`).
    attribute :link, :string, public?: true

    # The branch the entry came from (`"version"`, `"mail"`, a union source's id), its row's payload
    # and the facts its drawer lists (`MishkaCmsCore.Activity.Helpers.facts/1`, or the source's own).
    attribute :source, :string, public?: true
    attribute :payload, :map, public?: true
    attribute :facts, {:array, :term}, public?: true, default: []

    # What the drawer's read of one entry adds for its drawer (`ActivityEntry.find/4`): the label of
    # the record an email is about, a source's own read (`UnionSource.drawer_details/1`). `nil` on
    # every entry of a page, which reads nothing more.
    attribute :details, :map, public?: true
  end
end
