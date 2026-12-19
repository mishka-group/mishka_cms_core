# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload do
  @moduledoc """
  Processes uploaded file from consumed uploads and sets derived media attributes.

  Supports both create and update actions:
  - **Create**: requires at least one file, generates new UUID path through the configured provider.
    Sets all file attributes: `name`, `type`, `size`, `format`, `relative_path`, and what the
    picture measured (`MishkaCmsCore.Runtime.Media.put_picture/2`).
  - **Update**: skips when no new file uploaded. When a new file is provided,
    replaces at the same path, using a fresh key for an object. Only updates `size`, `format`,
    what the new picture measured, and `relative_path` (path changes only when the file extension changes, or when the old path
    was not a file of the row's own site folder, which is never replaced).
    `name` and `type` are left to the user's form input.

  A file is stored before its row is written, so when the write is refused (a name already in the
  site's library, a folder of another site) the stored file is removed with it
  (`MishkaCmsCore.Runtime.Media.Storage.discard/1`) and no file is left without a row. On
  create, where the name comes from the file, a name the library already holds is said as one
  sentence about the upload that names it, in place of the identity's error on `name` and
  `site_id`, fields the upload form does not draw.

  Before the transaction opens, the key of a remote object is reserved and its purge scheduled an
  hour ahead (`MishkaCmsCore.Runtime.Media.Storage.reserve/2`), so bytes stored by a process that
  dies before the commit are removed too. A refused write is discarded only after the rollback, so
  the rollback cannot take a retry job with it.

  An update that stored a new file fires `"cms_core:media:after_replace"`
  (`MishkaCmsCore.Runtime.Media.replace_event/0`) after it commits, with
  the row and `meta: %{actor:, site_id:, origin:}` as `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`
  hands its own events, beside the action's `after_update` (or `after_master_update`), which a
  rename fires too.

  Either way the entry's `path` must be a file a form's upload was staged as — see
  `MishkaCmsCore.Runtime.Media.staged_upload/2` — or nothing is copied, replaced or deleted and the
  action is refused: `media_files` reaches the action from the request as well, and the file it
  names is removed once stored.
  """

  use Ash.Resource.Change
  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Provider, Storage}
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_transaction(&reserve/1)
    |> Ash.Changeset.after_transaction(&forget_file_if_refused/2)
    |> Ash.Changeset.before_action(fn changeset ->
      media_files = Ash.Changeset.get_argument(changeset, :media_files) || []

      case {changeset.action.type, media_files} do
        {:create, []} ->
          refuse(
            changeset,
            dgettext_noop(
              "errors",
              "Please select a file to upload. An empty file cannot be uploaded."
            )
          )

        {_action_type, []} ->
          changeset

        {:create, [file | _]} ->
          process_create(changeset, file)

        {:update, [file | _]} ->
          process_update(changeset, file)
      end
    end)
  end

  defp reserve(changeset) do
    with [_ | _] <- Ash.Changeset.get_argument(changeset, :media_files) || [],
         {:ok, provider} <- reserving(changeset),
         {:ok, %{} = reserved} <- Storage.reserve(provider, site_id(changeset)) do
      Ash.Changeset.set_context(changeset, %{reserved_object: reserved})
    else
      _nothing_to_reserve -> changeset
    end
  end

  defp reserving(%{action: %{type: :update}, data: %{storage_provider: id}})
       when id != "local",
       do: Provider.fetch(id)

  defp reserving(changeset), do: Provider.for_site(site_id(changeset))

  defp reserved(changeset), do: changeset.context[:reserved_object]

  defp process_create(changeset, file) do
    with {:ok, path, client_name} <- extract_file_info(file, changeset),
         {:ok, file_info} <- validate_file(path, client_name, changeset),
         {:ok, stored} <- save_new_file(changeset, file_info) do
      changeset
      |> apply_create_attributes(file_info, stored.relative_path)
      |> mark_stored(stored, file_info.name)
    else
      {:error, error} -> add_file_error(changeset, error)
    end
  end

  defp process_update(changeset, file) do
    existing_path = Map.get(changeset.data, :relative_path)

    with {:ok, path, client_name} <- extract_file_info(file, changeset),
         {:ok, file_info} <- validate_file(path, client_name, changeset) do
      store_update(changeset, file_info, existing_path)
    else
      {:error, error} -> add_file_error(changeset, error)
    end
  end

  defp store_update(changeset, file_info, nil) do
    case save_new_file(changeset, file_info) do
      {:ok, stored} ->
        changeset
        |> apply_create_attributes(file_info, stored.relative_path)
        |> mark_stored(stored, nil)

      {:error, error} ->
        add_file_error(changeset, error)
    end
  end

  defp store_update(%{data: %{storage_provider: id}} = changeset, file_info, _path)
       when id != "local" do
    case Storage.replace(changeset.data, file_info, reserved(changeset)) do
      {:ok, stored} ->
        changeset
        |> Storage.retire()
        |> apply_update_attributes(file_info, stored.relative_path)
        |> mark_stored(stored, nil)

      {:error, reason} ->
        add_file_error(changeset, reason)
    end
  end

  defp store_update(changeset, file_info, existing_path),
    do: replace_file(changeset, file_info, existing_path)

  # ONLY A FILE OF THE ROW'S OWN FOLDER IS REPLACED. A path naming anything else — set while
  # `relative_path` could still be edited — is left where it is, and the upload is stored as a new
  # file of the row's own site.
  defp replace_file(changeset, file_info, existing_path) do
    case MishkaCmsCore.Runtime.Media.replace_file_in_storage(
           file_info,
           existing_path,
           changeset.data.site_id
         ) do
      {:ok, result_path} ->
        apply_update_attributes(changeset, file_info, result_path)

      {:error, :not_own_file} ->
        store_beside(changeset, file_info)

      {:error, error} ->
        add_file_error(changeset, error)
    end
  end

  defp store_beside(changeset, file_info) do
    case save_new_file(changeset, file_info) do
      {:ok, stored} ->
        changeset
        |> apply_update_attributes(file_info, stored.relative_path)
        |> mark_stored(stored, nil)

      {:error, error} ->
        add_file_error(changeset, error)
    end
  end

  # The file was stored for this write alone, so the write's changeset says where: a refused write
  # takes it away again. `name` is the name a create took from the file, `nil` where the person
  # typed it. A file replaced in place is not marked and stays.
  defp mark_stored(changeset, stored, name) do
    changeset
    |> Storage.stamp(stored)
    |> Ash.Changeset.set_context(%{stored_upload: %{file: stored, name: name}})
  end

  # `after_transaction` hooks run with the changeset as it was before the `before_action` that
  # stored the file, so the stored path is read from the refused write's own changeset.
  defp forget_file_if_refused(_changeset, {:error, refused} = result) do
    case refused_changeset(refused) do
      %Ash.Changeset{context: %{stored_upload: stored}} ->
        Storage.discard(stored.file)
        {:error, name_taken(refused, stored.name)}

      _not_stored ->
        result
    end
  end

  defp forget_file_if_refused(
         %{action: %{type: :update}, arguments: %{media_files: [_ | _]}} = changeset,
         {:ok, record} = written
       ) do
    meta = %{actor: changeset.context[:private][:actor], site_id: record.site_id}

    MishkaInstaller.Event.Hook.call(Media.replace_event(), record,
      meta: Map.put(meta, :origin, PluginHook.origin(changeset)),
      return: false
    )

    written
  end

  defp forget_file_if_refused(_changeset, written), do: written

  defp refused_changeset(%Ash.Changeset{} = refused), do: refused
  defp refused_changeset(%{changeset: %Ash.Changeset{} = refused}), do: refused
  defp refused_changeset(_error), do: nil

  defp name_taken(%{errors: [_ | _] = errors} = error, name) when is_binary(name) do
    case Enum.split_with(errors, &name_taken?/1) do
      {[], _others} ->
        error

      {_taken, others} ->
        taken =
          Ash.Error.Changes.InvalidAttribute.exception(
            field: :media_files,
            message:
              dgettext_noop(
                "errors",
                "A file named %{name} is already in this library. Rename it and upload again."
              ),
            vars: [name: name]
          )

        %{error | errors: [taken | others]}
    end
  end

  defp name_taken(error, _name), do: error

  defp name_taken?(%Ash.Error.Changes.InvalidAttribute{private_vars: private_vars}),
    do: private_vars[:constraint] == name_index()

  defp name_taken?(_error), do: false

  defp name_index do
    AshPostgres.DataLayer.Info.identity_index_names(MishkaCmsCore.Runtime.Media)[
      :unique_name_per_site
    ] ||
      "#{AshPostgres.DataLayer.Info.table(MishkaCmsCore.Runtime.Media)}_unique_name_per_site_index"
  end

  defp extract_file_info(file, changeset) do
    path = map_get(file, :path)
    client_name = map_get(file, :client_name)

    with false <- is_nil(path) or is_nil(client_name),
         {:ok, staged} <- MishkaCmsCore.Runtime.Media.staged_upload(path, site_id(changeset)) do
      {:ok, staged, client_name}
    else
      _invalid -> {:error, dgettext_noop("errors", "Invalid upload entry")}
    end
  end

  defp validate_file(path, client_name, changeset) do
    MishkaCmsCore.Runtime.Media.validate_and_process_file(%{
      file: Ash.Type.File.from_path(path),
      original_filename: client_name,
      site_id: site_id(changeset)
    })
  end

  defp save_new_file(changeset, file_info) do
    category_id = Ash.Changeset.get_attribute(changeset, :media_category_id)

    Storage.save(file_info, site_id(changeset), category_id, reserved(changeset))
  end

  defp site_id(changeset),
    do: Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

  defp apply_create_attributes(changeset, file_info, path) do
    changeset
    |> Ash.Changeset.force_change_attribute(:name, file_info.name)
    |> Ash.Changeset.force_change_attribute(:type, file_info.type)
    |> Ash.Changeset.force_change_attribute(:size, file_info.size)
    |> Ash.Changeset.force_change_attribute(:format, file_info.format)
    |> Ash.Changeset.force_change_attribute(:relative_path, path)
    |> MishkaCmsCore.Runtime.Media.put_picture(file_info.picture)
  end

  defp apply_update_attributes(changeset, file_info, path) do
    changeset
    |> Ash.Changeset.force_change_attribute(:size, file_info.size)
    |> Ash.Changeset.force_change_attribute(:format, file_info.format)
    |> Ash.Changeset.force_change_attribute(:relative_path, path)
    |> MishkaCmsCore.Runtime.Media.put_picture(file_info.picture)
  end

  defp add_file_error(changeset, %Ash.Error.Invalid{} = error) do
    Enum.reduce(error.errors, changeset, &Ash.Changeset.add_error(&2, &1))
  end

  defp add_file_error(changeset, message) when is_binary(message) do
    refuse(changeset, message)
  end

  defp add_file_error(changeset, {:unconfirmed, stored}) do
    changeset
    |> Ash.Changeset.set_context(%{stored_upload: %{file: stored, name: nil}})
    |> add_file_error(:store_failed)
  end

  defp add_file_error(changeset, _reason) do
    refuse(changeset, dgettext_noop("errors", "Could not store the uploaded file."))
  end

  # NO VALUE LINE AT ALL, which is what the struct form gives and the keyword form cannot:
  # `Ash.Changeset.add_error/2` always hands `:value` on, so a keyword without one renders
  # "Value: nil" under a message about an upload that is not nil. There is nothing to name here —
  # the value is the upload entry itself, a struct carrying a temporary path that says nothing to
  # whoever is reading the refusal — and the message already carries what went wrong.
  defp refuse(changeset, message) do
    Ash.Changeset.add_error(
      changeset,
      Ash.Error.Changes.InvalidAttribute.exception(field: :media_files, message: message)
    )
  end

  defp map_get(map, key) when is_atom(key) do
    Map.get(map, key) || Map.get(map, to_string(key))
  end
end
