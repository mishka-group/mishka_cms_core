# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.CanonicalLanguage do
  @moduledoc """
  Stores a record's language as its canonical language tag and refuses what is not a language —
  `MishkaCmsCore.Runtime.Languages.canonical/1`, the one rule every language field of the core and
  its extensions is held to.

  `"PT-br"` is stored `"pt-BR"`, `"zh-hant"` `"zh-Hant"` and the alias `"iw"` `"he"`; `"xx"`,
  `"English"` and `"en-u-nu-arab"` are refused on the field with "is not a language". A changeset
  that does not change the attribute, or sets it to `nil`, is left alone.

  `:attribute` names the field, `:language` unless given:

      changes do
        change {MishkaCmsCore.Runtime.Resources.Changes.CanonicalLanguage, attribute: :language},
          on: [:create, :update]
      end
  """
  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Languages

  @impl Ash.Resource.Change
  def change(changeset, opts, _context) do
    attribute = Keyword.get(opts, :attribute, :language)

    case Ash.Changeset.fetch_change(changeset, attribute) do
      {:ok, language} when is_binary(language) -> canonical(changeset, attribute, language)
      _unchanged_or_nil -> changeset
    end
  end

  defp canonical(changeset, attribute, language) do
    case Languages.canonical(language) do
      {:ok, code} ->
        Ash.Changeset.force_change_attribute(changeset, attribute, code)

      :error ->
        Ash.Changeset.add_error(changeset,
          field: attribute,
          message: dgettext_noop("errors", "is not a language")
        )
    end
  end
end
