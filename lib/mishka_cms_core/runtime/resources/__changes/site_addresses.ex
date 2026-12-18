# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.SiteAddresses do
  @moduledoc """
  Stores a Site's `host`, `frontend_domain` and each of its `allowed_origins` in ACE form
  (`MishkaCmsCore.Runtime.Idna`), so an admin may type `bücher.de` and the site is stored as
  `xn--bcher-kva.de`, the name a browser sends in `Host` and `Origin`.

  A value the conversion refuses (`xn--zz.com`, `ab--cd.com`, `my_app.example.com`, a host with a
  port) keeps its field's error, a sentence from `MishkaCmsCore.Runtime.Idna.message/1`. A field the
  changeset does not change is left alone, so the conversion runs only when an address is written.

  It is the first change of the Site's `create` and `update`, the two actions that take an
  address. Ash runs an action's own changes and validations before the resource's, so
  `DomainValidator` and the guarded_struct change `auto_wire` appends both read the ACE form.
  """
  use Ash.Resource.Change

  alias MishkaCmsCore.Runtime.Idna

  @impl Ash.Resource.Change
  def change(changeset, _opts, _context) do
    changeset
    |> converted(:host, &Idna.host/1)
    |> converted(:frontend_domain, &Idna.site_address/1)
    |> origins()
  end

  @impl Ash.Resource.Change
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  defp converted(changeset, field, convert) do
    case Ash.Changeset.fetch_change(changeset, field) do
      {:ok, value} when is_binary(value) and value != "" ->
        value |> convert.() |> put(changeset, field)

      _unchanged_or_empty ->
        changeset
    end
  end

  defp origins(changeset) do
    case Ash.Changeset.fetch_change(changeset, :allowed_origins) do
      {:ok, [_ | _] = origins} ->
        origins
        |> Enum.reduce_while({:ok, []}, &origin/2)
        |> then(fn
          {:ok, converted} -> {:ok, Enum.reverse(converted)}
          refused -> refused
        end)
        |> put(changeset, :allowed_origins)

      _unchanged_or_empty ->
        changeset
    end
  end

  defp origin(origin, {:ok, converted}) when is_binary(origin) do
    case Idna.site_address(origin) do
      {:ok, ace} -> {:cont, {:ok, [ace | converted]}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  defp origin(other, {:ok, converted}), do: {:cont, {:ok, [other | converted]}}

  defp put({:ok, value}, changeset, field),
    do: Ash.Changeset.force_change_attribute(changeset, field, value)

  defp put({:error, reason}, changeset, field),
    do: Ash.Changeset.add_error(changeset, field: field, message: Idna.message(reason))
end
