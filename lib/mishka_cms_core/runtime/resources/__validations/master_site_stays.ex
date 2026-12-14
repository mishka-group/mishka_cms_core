# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Validations.MasterSiteStays do
  @moduledoc """
  Keeps a master site that masters can sign in on.

  Masters sign in on the master site's web pages and nowhere else, so each of these would lock every
  master out with one click, and is refused:

  - switching off, archiving, deleting or unsetting the master site;
  - making the master site API-only through an edit;
  - moving the flag to a site that is switched off or API-only;
  - making a second master by creating or editing another site with the flag: `:set_as_master` is
    what moves it.

  Making another site master moves the flag, after which the old one can be changed.

  Every check but a create's holds against the database's own row, not the caller's copy of it:
  declared with `always_atomic?: true`, it is a condition of the write itself (`atomic/3`). A copy
  read before its site was made master cannot switch off, archive, remove, unset or make API-only
  the master site; the flag never moves to a site switched off or made API-only since the caller
  read it; and a copy read while its site was master can still change it once another site holds
  the flag. Only an edit that sets the flag reads the database first, for another master.

      validate MasterSiteStays, always_atomic?: true                        # :deactivate, :destroy, :permanent_destroy, :unset_as_master
      validate {MasterSiteStays, on: :update}, always_atomic?: true         # :update
      validate {MasterSiteStays, on: :set_as_master}, always_atomic?: true  # :set_as_master
      validate {MasterSiteStays, on: :create}                               # :create

  A bulk write whose sites it reads itself (a table's bulk Deactivate, an API edit) checks the
  rows it just read (`validate/3`), as a create does.
  """
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute

  @stays dgettext_noop("errors", "This is the master site. Make another site master first.")
  @reachable dgettext_noop(
               "errors",
               "Masters sign in on the master site's web pages, so it must be switched on and take web visits."
             )
  @one dgettext_noop(
         "errors",
         "Another site is the master site. Use Set Master to move it to this one."
       )

  @impl true
  def validate(changeset, opts, _context) do
    case refusal(changeset, opts[:on]) do
      nil -> :ok
      {field, message} -> {:error, field: field, message: message}
    end
  end

  @impl true
  def atomic(%{data: %Ash.Changeset.OriginalDataNotAvailable{}}, opts, _context),
    do: {:not_atomic, "#{inspect(__MODULE__)} on #{inspect(opts[:on])} reads the site it writes"}

  def atomic(changeset, opts, _context), do: held(changeset, opts[:on])

  defp held(_changeset, nil), do: if_master(:master, @stays)

  defp held(changeset, :update) do
    case wanted_master(changeset) do
      nil -> master_edit(changeset)
      {field, message} -> {:error, InvalidAttribute.exception(field: field, message: message)}
    end
  end

  defp held(_changeset, :set_as_master),
    do:
      {:atomic, [:active, :mode], expr(active == false or mode == :api_only),
       refused(:master, @reachable)}

  defp held(_changeset, on),
    do: {:not_atomic, "#{inspect(__MODULE__)} on #{inspect(on)} runs on the changeset"}

  defp master_edit(changeset) do
    cond do
      turned_off?(changeset, :active) or turned_off?(changeset, :master) ->
        if_master(:master, @stays)

      Ash.Changeset.get_attribute(changeset, :mode) == :api_only ->
        if_master(:mode, @reachable)

      true ->
        :ok
    end
  end

  defp wanted_master(changeset) do
    case Ash.Changeset.changing_attribute?(changeset, :master) and
           Ash.Changeset.get_attribute(changeset, :master) == true do
      true -> another_master(changeset) || unreachable(changeset)
      false -> nil
    end
  end

  defp if_master(field, message),
    do: {:atomic, [:master], expr(master == true), refused(field, message)}

  defp refused(field, message),
    do: expr(error(^InvalidAttribute, %{field: ^field, message: ^message}))

  defp refusal(%{data: %{master: true}}, nil), do: {:master, @stays}
  defp refusal(_changeset, nil), do: nil

  defp refusal(%{data: %{master: true}} = changeset, :update) do
    cond do
      turned_off?(changeset, :active) or turned_off?(changeset, :master) -> {:master, @stays}
      Ash.Changeset.get_attribute(changeset, :mode) == :api_only -> {:mode, @reachable}
      true -> nil
    end
  end

  defp refusal(changeset, on) when on in [:update, :create] do
    if Ash.Changeset.get_attribute(changeset, :master) == true,
      do: another_master(changeset) || unreachable(changeset),
      else: nil
  end

  defp refusal(changeset, :set_as_master), do: unreachable(changeset)

  defp turned_off?(changeset, attribute) do
    Ash.Changeset.changing_attribute?(changeset, attribute) and
      Ash.Changeset.get_attribute(changeset, attribute) == false
  end

  defp unreachable(changeset) do
    if Ash.Changeset.get_attribute(changeset, :active) == false or
         Ash.Changeset.get_attribute(changeset, :mode) == :api_only,
       do: {:master, @reachable},
       else: nil
  end

  defp another_master(changeset) do
    id = Ash.Changeset.get_attribute(changeset, :id)
    masters = Ash.Query.filter(changeset.resource, master == true)
    others = if is_nil(id), do: masters, else: Ash.Query.filter(masters, id != ^id)

    if Ash.exists?(others, authorize?: false), do: {:master, @one}
  end
end
