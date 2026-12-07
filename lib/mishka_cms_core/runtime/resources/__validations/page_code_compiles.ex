# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.PageCodeCompiles do
  @moduledoc """
  Refuses a page whose code will not compile, at the action boundary, before it is stored.

  A page's `template`, `events`, `infos` and `helpers` are Elixir by the time
  `MishkaCmsCore.Runtime.Compilers.LiveViewCompiler` is finished with them, and until this validation
  existed nothing read them first. What followed was quiet in a way that is worse than a crash: a
  page whose `precompile` is false — the default — is not compiled when it is saved, so the save
  succeeded, `MishkaCmsCore.Runtime.RuntimeStatus` reported `Ready`, and the first visitor got the
  500. A page whose module was already loaded kept serving the previous version, because the old code
  is only purged on the success branch, so the author's change simply never appeared.

  Running the check here rather than in a form means every writer gets it — the page form, the
  builder, the JSON:API and a seed script alike — which is the same reason `PathFormat` lives here.

  ## Live while typing, for an actor who may save

  The check runs at each change of an admin form, so the author sees the fault under the right box
  and never saves a mistake. It compiles the whole page, which costs a second, so it first asks
  `authorized?/2` whether the action's own policies let the actor write. An actor who will be refused
  costs no compile and is told `Forbidden` by the action as usual.

  The row as stored goes with it, or the row a copy is made from (`signing/1`), so each entry is
  checked with the signature state `Changes.SignCode` will store it with.

  The error is attached to the attribute it came from, so a form puts it under the right box.
  `MishkaCmsCore.Runtime.Authoring.CodeCheck` explains what it can and cannot catch.
  """

  use Ash.Resource.Validation

  alias MishkaCmsCore.Runtime.Authoring.CodeCheck

  @fields [:template, :events, :infos, :state, :helpers]

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def validate(changeset, _opts, context) do
    with true <- Enum.any?(@fields, &Ash.Changeset.changing_attribute?(changeset, &1)),
         true <- authorized?(changeset, context) do
      check(changeset)
    else
      _unchanged_or_refused -> :ok
    end
  end

  @doc """
  Whether the actor of `changeset` may run its action, asked of the resource's own policies, so the
  list of permissions that allow a write stays in one place.

  A write that is not authorized at all (`authorize?: false`: a seed, an install, a system job) is
  always allowed, so it is still compiled. Otherwise the policies are asked with `run_queries?: false`:
  the checks on a write are permission checks on the actor, whose permissions are already loaded, so
  it reads nothing. Asking does not run the validations again.
  """
  @spec authorized?(Ash.Changeset.t(), map()) :: boolean()
  def authorized?(%{context: %{private: %{authorize?: false}}}, _context), do: true

  def authorized?(changeset, %{actor: actor}),
    do: Ash.can?(changeset, actor, run_queries?: false)

  defp check(changeset) do
    case CodeCheck.check(page(changeset), signing(changeset)) do
      :ok ->
        :ok

      {:error, [fault | _rest]} ->
        {:error, field: field(fault.tab), message: CodeCheck.message(fault)}
    end
  end

  @doc """
  How `CodeCheck` signs the code of `changeset` for its rehearsal, the way `Changes.SignCode` will
  sign it: against the row's `code_source` when the write copies another row, otherwise against the
  row as stored.
  """
  @spec signing(Ash.Changeset.t()) :: keyword()
  def signing(%{context: %{code_source: %{} = source}}), do: [source: source]
  def signing(changeset), do: [stored: changeset.data]

  # THE WHOLE PAGE, not just what changed. A helper that a handler calls may be the thing that was
  # deleted, so checking the fragment in isolation would pass a page that no longer compiles.
  defp page(changeset) do
    Map.new(@fields, fn field -> {field, Ash.Changeset.get_attribute(changeset, field)} end)
  end

  # A fault in the assembled module belongs to no single box; the template is where an author looks
  # first and is by far the most likely source.
  defp field(:page), do: :template
  defp field(tab), do: tab

  @impl true
  def atomic(_changeset, _opts, _context), do: :ok

  @impl true
  def describe(_opts) do
    [message: "Validates that the page's template, handlers and helpers compile", vars: []]
  end
end
