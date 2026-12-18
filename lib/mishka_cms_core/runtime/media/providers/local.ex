# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Providers.Local do
  @moduledoc """
  The built-in media provider for the host's uploads directory. Existing media keeps its
  filesystem path and the host still serves local files with Plug.Static.
  """
  use MishkaCmsCore.ProviderRegistry, event: "media:providers", priority: 10

  alias MishkaCmsCore.Runtime.Media

  @behaviour Media.Provider

  @impl true
  def id, do: "local"

  @impl true
  # Source is a staged upload. active/1 confines the target to this site's media directory.
  # sobelow_skip ["Traversal.FileModule"]
  def put(key, source, _type) do
    with {:ok, path} <- active(key),
         :ok <- File.mkdir_p(Path.dirname(path)) do
      File.cp(source, path)
    end
  end

  @impl true
  def head(key) do
    with {:ok, path} <- active(key) do
      case File.stat(path) do
        {:ok, %{type: :regular, size: size}} -> {:ok, size}
        {:ok, _not_regular} -> {:error, :not_found}
        {:error, :enoent} -> {:error, :not_found}
        {:error, _reason} = error -> error
      end
    end
  end

  @impl true
  # active/1 checks the site and rejects paths outside its media directory.
  # sobelow_skip ["Traversal.FileModule"]
  def stream(key, opts) do
    with {:ok, _size} <- head(key), {:ok, path} <- active(key) do
      case opts[:range] do
        nil ->
          {:ok, File.stream!(path, 65_536)}

        {first, last} ->
          {:ok, File.stream!(path, last - first + 1, read_offset: first) |> Stream.take(1)}
      end
    end
  end

  @impl true
  # active/1 checks the site and rejects paths outside its media directory.
  # sobelow_skip ["Traversal.FileModule"]
  def delete(key) do
    with {:ok, path} <- active(key) do
      case File.rm(path) do
        {:error, :enoent} -> :ok
        result -> result
      end
    end
  end

  defp active(key) do
    with [site_id, "media", _rest] <- String.split(key, "/", parts: 3),
         {:ok, %{active: path}} <- Media.storage_paths("/uploads/" <> key, site_id) do
      {:ok, path}
    else
      _outside -> {:error, :not_own_file}
    end
  end
end
