# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Activity.EntryResource do
  @moduledoc """
  What both tables over the activity log start with: the whole log
  (`MishkaCmsCore.Activity.ActivityEntry`) and one record's story
  (`MishkaCmsCore.Activity.RecordEntry`). Each is a read-only resource of the Simple data layer with
  a manual read, a gervaz table, policies and the entry's attributes
  (`MishkaCmsCore.Activity.EntryAttributes`).

      use MishkaCmsCore.Activity.EntryResource
  """

  @doc false
  defmacro __using__(_opts) do
    quote do
      use Ash.Resource,
        domain: MishkaCmsCore.Activity.Domain,
        data_layer: Ash.DataLayer.Simple,
        extensions: [MishkaGervaz.Resource],
        authorizers: [Ash.Policy.Authorizer],
        fragments: [MishkaCmsCore.Activity.EntryAttributes],
        primary_read_warning?: false

      use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
    end
  end
end
