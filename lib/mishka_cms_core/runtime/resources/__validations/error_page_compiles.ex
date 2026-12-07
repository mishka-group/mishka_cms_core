# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.ErrorPageCompiles do
  @moduledoc """
  Refuses an Error Page whose code will not compile, before it is stored, as
  `MishkaCmsCore.Runtime.Resources.Validations.PageCodeCompiles` refuses a page.

  All the entries of an Error Page, its root layout and its helpers compile into one module, so one
  entry that calls a function nobody defines would take the site's 404, its 500 and its offline page
  with it.

  The error is on the attribute the fault is in and names the entry: "The 404 page: …". Only a write
  that changes `:error_pages`, `:root_layout_template` or `:helpers` is judged, so a row stored before
  the rule stays editable.

  It is live, as a page's is: an admin form asks it at each change, so the author sees the fault
  while typing. Because it compiles, it first asks
  `MishkaCmsCore.Runtime.Resources.Validations.PageCodeCompiles.authorized?/2` whether the actor may
  write, so one who will be refused costs no compile. `restore_version` declares it
  `before_action?: true` instead, as nothing is typed there.
  `MishkaCmsCore.Runtime.Resources.Validations.TemplateCompiles`, which reads the markup alone, is
  always live.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Authoring.CodeCheck
  alias MishkaCmsCore.Runtime.Resources.Validations.{PageCodeCompiles, TemplateCompiles}

  @fields [:error_pages, :root_layout_template, :helpers]

  @impl true
  def validate(changeset, _opts, context) do
    with true <- Enum.any?(@fields, &Ash.Changeset.changing_attribute?(changeset, &1)),
         true <- PageCodeCompiles.authorized?(changeset, context),
         {:error, {part, fault}} <-
           CodeCheck.error_page(error_page(changeset), PageCodeCompiles.signing(changeset)) do
      {:error, field: field(part), message: message(part, CodeCheck.message(fault))}
    else
      _unchanged_or_compiles -> :ok
    end
  end

  # The whole row, not just what changed: an entry may call a helper this write removes.
  defp error_page(changeset),
    do: Map.new(@fields, &{&1, Ash.Changeset.get_attribute(changeset, &1)})

  defp field({:status, _status}), do: :error_pages
  defp field(field), do: field

  defp message({:status, status}, detail), do: TemplateCompiles.status_refusal(status, detail)
  defp message(_shared, detail), do: detail

  @impl true
  def atomic(_changeset, _opts, _context), do: :ok

  @impl true
  def describe(_opts) do
    [
      message: "Validates that the error page's entries, root layout and helpers compile",
      vars: []
    ]
  end
end
