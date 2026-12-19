# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Providers.Local do
  @moduledoc """
  The built-in media provider for the host's uploads directory. Existing media keeps its
  filesystem path and the host still serves local files with Plug.Static. It needs no setting.

  A key is `<site_id>/media/…`, the site the call is for, confined to that site's media folder
  by `MishkaCmsCore.Runtime.Media.storage_paths/2`; any other key is `{:error, :not_own_file}`.
  The source of `put/4` is a staged upload or a renderer's private output. A range of `stream/3`
  is read as one chunk.
  """
  use MishkaCmsCore.Runtime.Media.Provider,
    id: "local",
    label: gettext_noop("This server's disk"),
    priority: 10

  alias MishkaCmsCore.Runtime.Media

  @impl true
  def settings, do: []

  @impl true
  def ready?(_site_id), do: true

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def put(site_id, key, source, _type) do
    with {:ok, path} <- active(site_id, key),
         :ok <- File.mkdir_p(Path.dirname(path)) do
      File.cp(source, path)
    end
  end

  @impl true
  def head(site_id, key) do
    with {:ok, path} <- active(site_id, key) do
      case File.stat(path) do
        {:ok, %{type: :regular, size: size}} -> {:ok, size}
        {:ok, _not_regular} -> {:error, :not_found}
        {:error, :enoent} -> {:error, :not_found}
        {:error, _reason} = error -> error
      end
    end
  end

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def stream(site_id, key, opts) do
    with {:ok, _size} <- head(site_id, key), {:ok, path} <- active(site_id, key) do
      case opts[:range] do
        nil ->
          {:ok, File.stream!(path, 65_536)}

        {first, last} ->
          {:ok, File.stream!(path, last - first + 1, read_offset: first) |> Stream.take(1)}
      end
    end
  end

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def delete(site_id, key) do
    with {:ok, path} <- active(site_id, key) do
      case File.rm(path) do
        {:error, :enoent} -> :ok
        result -> result
      end
    end
  end

  defp active(site_id, key) do
    with [^site_id, "media", _rest] <- String.split(key, "/", parts: 3),
         {:ok, %{active: path}} <- Media.storage_paths("/uploads/" <> key, site_id) do
      {:ok, path}
    else
      _outside -> {:error, :not_own_file}
    end
  end
end
