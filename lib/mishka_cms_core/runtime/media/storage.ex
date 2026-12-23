# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Storage do
  @moduledoc """
  A public path identifies a media record. An object key identifies one version of its bytes.
  A replacement keeps its address but gets a fresh key, so a refused write cannot destroy the
  version the database still points to. The provider id travels with the record, so a site that
  picks another provider later still reads, replaces and deletes its older files where they are.

  ## An object nobody owns

  Bytes are stored before their row is written. A write the database refuses removes them again
  (`discard/1`), but a process that dies between the two cannot. So before a remote object is
  stored, `reserve/2` schedules its purge an hour ahead, outside any transaction: by then a
  committed row owns the key and the job does nothing, while bytes no row names are removed.

  ## System reads

  `find/2` and `owned?/3` read with `authorize?: false`: they run for a visitor's request or a
  job, where there is no actor, and they read only the row of the site and path or key they are
  given. Who may see the file is decided before them, by the host's uploads gate.

  ## Prefixes

  A new local file is named `<uuid><ext>`, a remote object's address `obj-<uuid><ext>`. The prefix
  keeps local media on the filesystem-only path, including on a site that has since picked a
  remote store (`object_path?/1`). It never selects a provider or names an object.
  """
  require Ash.Query

  alias MishkaCmsCore.Runtime.{Media, SiteIcon}
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider}
  alias MishkaCmsCore.Runtime.Workers.MediaPurgeWorker

  @reserve_for 3600

  @doc """
  Reserves the key of the next object stored through `provider` for `site_id` and schedules its
  purge an hour ahead (see "An object nobody owns"). Run it outside the write's transaction, so a
  rollback cannot take the job with it. `{:ok, nil}` for the local provider, which needs none.
  """
  @spec reserve(module(), String.t()) :: {:ok, map() | nil} | {:error, term()}
  def reserve(Media.Providers.Local, _site_id), do: {:ok, nil}

  def reserve(provider, site_id) do
    file = %{site_id: site_id, storage_provider: provider.id(), storage_key: Ash.UUID.generate()}

    with :ok <- MediaPurgeWorker.enqueue(file, schedule_in: @reserve_for), do: {:ok, file}
  end

  @doc """
  Stores the inspected upload as a new file of `site_id`, through the site's provider, under the
  key `reserved` (`reserve/2`) when given. A caller must discard it if the database refuses the
  write.
  """
  @spec save(map(), String.t(), String.t() | nil, map() | nil) :: {:ok, map()} | {:error, term()}
  def save(info, site_id, category_id, reserved \\ nil) do
    with {:ok, provider} <- Provider.for_site(site_id) do
      path =
        "/uploads/#{site_id}/media/#{category_id || "uncategorized"}/#{filename(provider)}#{info.extension}"

      store(provider, info, path, site_id, reserved)
    end
  end

  defp filename(Media.Providers.Local), do: Ash.UUID.generate()
  defp filename(_provider), do: "obj-" <> Ash.UUID.generate()

  @doc """
  Stores the inspected upload as the new version of the remote `media`, at the same address, or
  beside it under the new extension. The previous version stays until `retire/1` purges it.
  """
  @spec replace(map(), map(), map() | nil) :: {:ok, map()} | {:error, term()}
  def replace(media, info, reserved \\ nil) do
    with {:ok, provider} <- Provider.fetch(media.storage_provider),
         {:ok, old} <- Media.own_file(:replace, media.relative_path, media.site_id) do
      store(provider, info, Media.replaced_path(old.relative, info), media.site_id, reserved)
    else
      :error -> {:error, :not_own_file}
      {:error, _reason} = error -> error
    end
  end

  defp store(provider, info, path, site_id, reserved) do
    with {:ok, %{relative: relative}} <- Media.own_file(:save, path, site_id),
         {:ok, object} <- reserved(provider, site_id, reserved) do
      put(provider, info, relative, site_id, object)
    else
      :error -> {:error, :not_own_file}
      {:error, _reason} = error -> error
    end
  end

  defp reserved(provider, site_id, %{site_id: site_id, storage_provider: id} = reserved) do
    if id == provider.id(), do: {:ok, reserved}, else: reserve(provider, site_id)
  end

  defp reserved(provider, site_id, _none), do: reserve(provider, site_id)

  # sobelow_skip ["Traversal.FileModule"]
  defp put(provider, info, relative, site_id, object) do
    file = %{
      site_id: site_id,
      relative_path: relative,
      storage_provider: provider.id(),
      storage_key: object && object.storage_key
    }

    case Provider.put(
           provider,
           site_id,
           key(file),
           info.source_path,
           Media.content_type(relative)
         ) do
      :ok ->
        File.rm(info.source_path)
        {:ok, file}

      {:error, _reason} ->
        {:error, {:unconfirmed, file}}
    end
  end

  @doc """
  The provider key of a file: its path under `/uploads/` for a local one, else the `"original"`
  object of its version.
  """
  @spec key(map()) :: String.t()
  def key(%{storage_provider: "local", relative_path: "/uploads/" <> key}), do: key
  def key(file), do: key(file, "original")

  @doc "The provider key of the object `name` (`\"original\"` or a variant's file) of a version."
  @spec key(map(), String.t()) :: String.t()
  def key(%{site_id: site_id, storage_key: id}, name), do: "#{site_id}/media/#{id}/#{name}"

  @doc """
  Resolves an object address only through the live row of the site in the URL:
  `{:ok, provider, file}`, `{:error, :not_found}`, `{:error, :unavailable}`, or `:local` for a
  path that is not an object's (`object_path?/1`). One query.
  """
  @spec find(String.t(), String.t()) ::
          {:ok, module(), map()} | {:error, :not_found | :unavailable} | :local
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

  @doc "Whether `path` names a remote object's address, `…/obj-<uuid><ext>`, with no query."
  @spec object_path?(term()) :: boolean()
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

  @doc """
  `:ok` while the row `file.id` still owns its version; otherwise queues the version's purge, for
  a renderer that wrote variants while the previous version was being purged.
  """
  @spec check_version(map()) :: :ok | {:error, term()}
  def check_version(file) do
    if owned?(file.site_id, file.storage_key, file.id),
      do: :ok,
      else: MediaPurgeWorker.enqueue(file)
  end

  @doc """
  Whether a row of `site_id`, archived or not, holds the version `key`: the row `media_id`, or any
  row when it is `nil` (an object stored before its row was written). Both archive states are read
  in one query, so a restore between two reads cannot hide an owned version from both.
  """
  @spec owned?(String.t(), String.t(), String.t() | nil) :: boolean()
  def owned?(site_id, key, media_id) do
    query =
      Media
      |> Ash.Query.for_read(:master_get, %{}, authorize?: false)
      |> Ash.Query.filter(site_id == ^site_id and storage_key == ^key)

    query = if media_id, do: Ash.Query.filter(query, id == ^media_id), else: query
    Ash.exists?(query, authorize?: false)
  end

  @doc "A private copy for a renderer. Plug removes it when the calling process ends."
  @spec download(module(), map()) :: {:ok, Path.t()} | {:error, term()}
  def download(provider, file) do
    with {:ok, path} <- Plug.Upload.random_file("mishka_media"),
         {:ok, chunks} <- Provider.stream(provider, file.site_id, key(file), []),
         :ok <- copy(chunks, path, file.size) do
      {:ok, path}
    else
      {:error, _reason} = error -> error
      _no_tmp -> {:error, :no_tmp}
    end
  end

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

  @doc """
  The `thumb` picture of each archived row, as a `data:` URL or `nil`, in the rows' order. Local
  rows read the copy kept on disk; remote ones are fetched at the same time, a few at once, so a
  page of archived pictures costs about one provider round trip, not one per row.
  """
  @spec thumbnails([map()]) :: [String.t() | nil]
  def thumbnails(rows) do
    rows
    |> Task.async_stream(&thumbnail/1, max_concurrency: 8, ordered: true, timeout: 15_000)
    |> Enum.map(fn
      {:ok, url} -> url
      {:exit, _timeout} -> nil
    end)
  end

  defp thumbnail(%{archived_at: nil}), do: nil
  defp thumbnail(%{type: type}) when type != :images, do: nil

  defp thumbnail(%{storage_provider: "local"} = row),
    do: Media.get_archived_image_data_uri(row.relative_path, row.site_id, row.format)

  defp thumbnail(row) do
    with {:ok, provider} <- Provider.fetch(row.storage_provider),
         {:ok, spec} <- Derivatives.spec(:thumb),
         name = Derivatives.filename({:thumb, spec}),
         {:ok, chunks} <- Provider.stream(provider, row.site_id, key(row, name), []) do
      "data:" <> MIME.from_path(name) <> ";base64," <> Base.encode64(Enum.join(chunks))
    else
      _missing -> nil
    end
  end

  @doc "Private arguments for a create action that follows a successful upload."
  @spec arguments(map(), map() | nil) :: map()
  def arguments(file, picture),
    do: %{stored_path: file.relative_path, stored_object: file, picture: picture}

  @doc "Writes the stored file's provider and key on the row being created or replaced."
  @spec stamp(Ash.Changeset.t(), map() | nil) :: Ash.Changeset.t()
  def stamp(changeset, nil), do: changeset

  def stamp(changeset, file) do
    changeset
    |> Ash.Changeset.force_change_attribute(:storage_provider, file.storage_provider)
    |> Ash.Changeset.force_change_attribute(:storage_key, file.storage_key)
  end

  @doc """
  Makes the write compare the version it replaces, then queues that version's purge inside the
  transaction. A second editor cannot replace a file that changed after the form was opened, or
  schedule the deletion of the wrong object.
  """
  @spec retire(Ash.Changeset.t()) :: Ash.Changeset.t()
  def retire(changeset) do
    file = changeset.data

    changeset
    |> Ash.Changeset.filter(storage_key: file.storage_key)
    |> Ash.Changeset.after_action(fn _changeset, record ->
      with :ok <- MediaPurgeWorker.enqueue(file), do: {:ok, record}
    end)
  end

  @doc """
  The change of a permanent delete: a local file is removed before the row, a remote version is
  purged by a job queued in the transaction.
  """
  @spec destroy(Ash.Changeset.t(), map()) :: Ash.Changeset.t()
  def destroy(%{data: %{storage_provider: "local"}} = changeset, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      discard(changeset.data)
      changeset
    end)
  end

  def destroy(changeset, _context), do: retire(changeset)

  @doc """
  Hides an archived file, and drops what the site's icons keep of it
  (`MishkaCmsCore.Runtime.SiteIcon.forget_file/2`). A remote object never has a public address:
  the archive filter alone hides the original and every variant, so nothing is copied or deleted.
  """
  @spec archive(map()) :: term()
  def archive(row) do
    SiteIcon.forget_file(row.site_id, row.relative_path)
    hide(row)
  end

  defp hide(%{storage_provider: "local"} = row),
    do: Media.archive_file(row.relative_path, row.site_id)

  defp hide(_row), do: :ok

  @doc "Shows a restored file again; a remote one has its variants made again."
  @spec restore(map()) :: term()
  def restore(%{storage_provider: "local"} = row),
    do: Media.unarchive_file(row.relative_path, row.site_id)

  def restore(row), do: Derivatives.enqueue(row.site_id, row.relative_path)

  @doc "Removes a stored file no row keeps; a remote one is queued for a purge when the delete fails."
  @spec discard(map()) :: term()
  def discard(%{storage_provider: "local"} = file),
    do: Media.delete_file_from_storage(file.relative_path, file.site_id)

  def discard(file) do
    with {:ok, provider} <- Provider.fetch(file.storage_provider),
         :ok <- Provider.delete(provider, file.site_id, key(file)) do
      :ok
    else
      {:error, _reason} -> MediaPurgeWorker.enqueue(file)
    end
  end
end
