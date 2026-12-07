# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.SignCode do
  @moduledoc """
  Signs each stored snippet on the way in, so the compiler can tell what this application wrote.

  `MishkaCmsCore.Runtime.Authoring.CodeSignature` holds the rule and is off unless a key is
  configured; with no key this change is a no-op and nothing about the row changes.

  ## Why here rather than at each caller

  There are five ways code reaches these attributes — the builder, the Gervaz form, the JSON:API, a
  seed and the kit installer — and a signature applied at four of them is worth nothing, because the
  fifth is the one an attacker would use. The action boundary is the only place all five pass
  through.

  It runs on every write action that carries `Validations.CodeChange`, and after it: there is no
  point signing a write that is about to be refused. That is the four resources that store code and
  their three drafts, because a draft's code runs in its preview and becomes a new page's,
  layout's or error page's code when the draft is published.

  ## Only what this write brings

  A write carries a whole list, and most of its entries are the ones already stored. Signing every
  entry would let any save sign whatever somebody planted beside the entry the author changed, so
  each entry goes through `CodeSignature.put_new/2` against the row as stored: code new to the row
  is signed, and code already stored keeps its trust, so an unsigned entry stays unsigned and inert.

  `MishkaCmsCore.Runtime.Authoring.CodeAudit.resign/0` is the one writer that signs stored code. It
  says so with `context: %{code_signing: :resign}`, a context that only code can set, and every
  entry is then signed with `CodeSignature.put/1`.

  ## A copy carries its source's trust

  A write that copies code from another row — a translation, a duplicate — names that row's code
  fields as `context: %{code_source: %{helpers: [...], ...}}`. Its entries then go through
  `CodeSignature.carry/2`: each keeps the trust of the source entry at its position, so a copy
  neither signs what its source held unsigned nor loses what it held signed.
  """

  use Ash.Resource.Change

  alias MishkaCmsCore.Runtime.Authoring.CodeSignature

  @code_fields [:events, :infos, :state, :helpers]

  @doc """
  The context a write that copies `source` merges into its own, naming `source`'s code fields as its
  `code_source`, so each copied entry carries the trust the source's entry at its position holds.

      context: Map.merge(%{page_code: :fork}, SignCode.copying(page))
  """
  @spec copying(map()) :: %{code_source: map()}
  def copying(%{} = source), do: %{code_source: Map.take(source, @code_fields)}

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def change(changeset, _opts, _context) do
    case CodeSignature.enabled?() do
      false -> changeset
      true -> Enum.reduce(@code_fields, changeset, &sign_field/2)
    end
  end

  defp sign_field(field, changeset) do
    with true <- declared?(changeset.resource, field),
         true <- Ash.Changeset.changing_attribute?(changeset, field),
         entries when is_list(entries) <- Ash.Changeset.get_attribute(changeset, field) do
      Ash.Changeset.force_change_attribute(changeset, field, signed(changeset, field, entries))
    else
      _unchanged_or_absent -> changeset
    end
  end

  defp signed(%{context: %{code_signing: :resign}}, _field, entries),
    do: Enum.map(entries, &CodeSignature.put/1)

  defp signed(%{context: %{code_source: %{} = source}}, field, entries),
    do: CodeSignature.carry(entries, Map.get(source, field))

  defp signed(changeset, field, entries),
    do: CodeSignature.put_new(entries, Map.get(changeset.data, field))

  defp declared?(resource, field), do: Ash.Resource.Info.attribute(resource, field) != nil

  # NOT ATOMIC. The signature is computed from the code in this changeset, which the database cannot
  # do — and `:ok` here would let an atomic update store code with no signature at all, which the
  # compiler would then refuse to run.
  @impl true
  def atomic(_changeset, _opts, _context),
    do: {:not_atomic, "a signature is computed from the code being written"}
end
