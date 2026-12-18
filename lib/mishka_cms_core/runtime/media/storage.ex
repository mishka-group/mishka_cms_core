# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Storage do
  @moduledoc """
  A public path identifies a media record. An object key identifies one version of its bytes.
  A replacement keeps its address but gets a fresh key, so a refused write cannot destroy the
  version the database still points to. The provider id travels with the record.
  """
  require Ash.Query

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider}
  alias MishkaCmsCore.Runtime.Workers.MediaPurgeWorker

  @doc "Store the inspected upload. A caller must discard it if the database refuses the write."
  def save(info, site_id, category_id) do
    with {:ok, provider} <- Provider.fetch(Provider.default()) do
      path =
        "/uploads/#{site_id}/media/#{category_id || "uncategorized"}/#{filename(provider)}#{info.extension}"

      store(provider, info, path, site_id)
    end
  end

  # The prefix keeps existing local media on the filesystem-only path, including an installation
  # that has since enabled a remote store. It never selects a provider or names an object.
  defp filename(Media.Providers.Local), do: Ash.UUID.generate()
  defp filename(_provider), do: "obj-" <> Ash.UUID.generate()

  def replace(media, info) do
    with {:ok, provider} <- Provider.fetch(media.storage_provider),
         {:ok, old} <- Media.own_file(:replace, media.relative_path, media.site_id) do
      store(provider, info, Media.replaced_path(old.relative, info), media.site_id)
    else
      :error -> {:error, :not_own_file}
      {:error, _reason} = error -> error
    end
  end

  defp store(provider, info, path, site_id) do
    case Media.own_file(:save, path, site_id) do
      {:ok, %{relative: relative}} -> put(provider, info, relative, site_id)
      :error -> {:error, :not_own_file}
    end
  end

  # The upload checks identify the staging file. Remove it only after the provider accepts it.
  # sobelow_skip ["Traversal.FileModule"]
  defp put(provider, info, relative, site_id) do
    file = %{
      site_id: site_id,
      relative_path: relative,
      storage_provider: provider.id(),
      storage_key: if(provider != Media.Providers.Local, do: Ash.UUID.generate())
    }

    case provider.put(key(file), info.source_path, MIME.from_path(relative)) do
      :ok ->
        File.rm(info.source_path)
        {:ok, file}

      {:error, _reason} ->
        # The service may have completed the write before the connection failed.
        {:error, {:unconfirmed, file}}
    end
  end

  def key(%{storage_provider: "local", relative_path: "/uploads/" <> key}), do: key
  def key(file), do: key(file, "original")
  def key(%{site_id: site_id, storage_key: id}, name), do: "#{site_id}/media/#{id}/#{name}"

  @doc "Resolve an object address only through the live row of the site in the URL."
  def find(site_id, path) do
    if object_path?(path) do
      with {:ok, ^site_id} <- Ecto.UUID.cast(site_id),
           {:ok, %{relative: ^path}} <- Media.storage_paths(path, site_id),
           {:ok, %{} = file} <- lookup(site_id, path),
           {:ok, provider} <- Provider.fetch(file.storage_provider) do
        {:ok, provider, file}
      else
        {:error, _reason} -> {:error, :unavailable}
        _invalid_or_archived -> {:error, :not_found}
      end
    else
      :local
    end
  end

  def object_path?(path) when is_binary(path) do
    case path |> Path.basename() |> URI.decode() |> Path.rootname() do
      "obj-" <> <<id::binary-size(36)>> -> Ecto.UUID.cast(id) == {:ok, id}
      _local -> false
    end
  end

  def object_path?(_other), do: false

  defp lookup(site_id, path) do
    Media
    |> Ash.Query.filter(
      relative_path == ^path and not is_nil(storage_key) and storage_provider != "local"
    )
    |> Ash.Query.select([:site_id, :relative_path, :storage_key, :storage_provider, :size])
    |> Ash.read_one(tenant: site_id, authorize?: false)
  end

  # The previous version's purge may have run while the renderer was working.
  def check_version(file) do
    if owned?(file.site_id, file.storage_key, file.id),
      do: :ok,
      else: MediaPurgeWorker.enqueue(file)
  end

  # Read both archive states in one snapshot. A restore between two separate
  # reads could hide an owned version from both. A failed PUT has no row id.
  @doc false
  def owned?(site_id, key, media_id) do
    query =
      Media
      |> Ash.Query.for_read(:master_get, %{}, authorize?: false)
      |> Ash.Query.filter(site_id == ^site_id and storage_key == ^key)

    query = if media_id, do: Ash.Query.filter(query, id == ^media_id), else: query
    Ash.exists?(query, authorize?: false)
  end

  @doc "A private copy for a renderer. Plug removes it when the calling process ends."
  def download(provider, file) do
    with {:ok, path} <- Plug.Upload.random_file("mishka_media"),
         {:ok, chunks} <- provider.stream(key(file), []),
         :ok <- copy(chunks, path, file.size) do
      {:ok, path}
    else
      {:error, _reason} = error -> error
      _no_tmp -> {:error, :no_tmp}
    end
  end

  # The destination is a fresh Plug.Upload.random_file/1 in the caller's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp copy(chunks, path, size) do
    Stream.into(chunks, File.stream!(path)) |> Stream.run()

    case File.stat(path) do
      {:ok, %{size: ^size}} -> :ok
      _truncated -> {:error, :incomplete}
    end
  rescue
    _read_or_write_error -> {:error, :unavailable}
  end

  def thumbnail(%{storage_provider: "local"} = row),
    do: Media.get_archived_image_data_uri(row.relative_path, row.site_id, row.format)

  def thumbnail(row) do
    with {:ok, provider} <- Provider.fetch(row.storage_provider),
         {:ok, spec} <- Derivatives.spec(:thumb),
         name = Derivatives.filename({:thumb, spec}),
         {:ok, chunks} <- provider.stream(key(row, name), []) do
      "data:" <> MIME.from_path(name) <> ";base64," <> Base.encode64(Enum.join(chunks))
    else
      _missing -> nil
    end
  end

  @doc "Private arguments for a create action that follows a successful upload."
  def arguments(file, picture),
    do: %{stored_path: file.relative_path, stored_object: file, picture: picture}

  def stamp(changeset, nil), do: changeset

  def stamp(changeset, file) do
    changeset
    |> Ash.Changeset.force_change_attribute(:storage_provider, file.storage_provider)
    |> Ash.Changeset.force_change_attribute(:storage_key, file.storage_key)
  end

  # Compare the version as part of the write. A second editor cannot replace a file that
  # changed after the form was opened, or schedule the deletion of the wrong object.
  def retire(changeset) do
    file = changeset.data

    changeset
    |> Ash.Changeset.filter(storage_key: file.storage_key)
    |> Ash.Changeset.after_action(fn _changeset, record ->
      with :ok <- MediaPurgeWorker.enqueue(file), do: {:ok, record}
    end)
  end

  def destroy(%{data: %{storage_provider: "local"}} = changeset, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      discard(changeset.data)
      changeset
    end)
  end

  def destroy(changeset, _context), do: retire(changeset)

  # Remote objects never have a public address. The archive filter alone hides the original
  # and all variants, so no copy or delete is needed to archive or restore an object.
  def archive(%{storage_provider: "local"} = row),
    do: Media.archive_file(row.relative_path, row.site_id)

  def archive(_row), do: :ok

  def restore(%{storage_provider: "local"} = row),
    do: Media.unarchive_file(row.relative_path, row.site_id)

  def restore(row), do: Derivatives.enqueue(row.site_id, row.relative_path)

  def discard(%{storage_provider: "local"} = file),
    do: Media.delete_file_from_storage(file.relative_path, file.site_id)

  def discard(file) do
    with {:ok, provider} <- Provider.fetch(file.storage_provider),
         :ok <- provider.delete(key(file)) do
      :ok
    else
      {:error, _reason} -> MediaPurgeWorker.enqueue(file)
    end
  end
end
