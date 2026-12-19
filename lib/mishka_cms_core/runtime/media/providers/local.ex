# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Providers.Local do
  @moduledoc """
  The built-in media provider for the host's uploads directory. Existing media keeps its
  filesystem path and the host still serves local files with Plug.Static. It needs no setting.

  A key is `<site_id>/media/…`, the site the call is for, confined to that site's media folder
  by `MishkaCmsCore.Runtime.Media.storage_paths/2`; any other key is `{:error, :not_own_file}`.
  The source of `put/5` is a staged upload or a renderer's private output, copied next to its
  place and renamed into it, so a reader never sees half a file. A range of `stream/3` is read
  as one chunk.

  ## A folder of the caller's own

  With `store: [root: folder]` in the options of a call, the object lives under `folder`
  instead, which the caller keeps outside every directory the host serves: a key is
  `<site_id>/…`, a relative path that stays inside the folder (`Path.safe_relative/1`), and
  only these characters: letters, digits, `.`, `_`, `-` and `/`. `path/3` names the file, so the
  caller can send it from its own access-checked route. This provider signs no address
  (`MishkaCmsCore.Runtime.Media.Provider.presign/4` answers `{:error, :unsupported}`): a link to
  a private file means the rules of whoever owns it, so its route serves the bytes.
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
  def put(site_id, key, source, _type, opts) do
    with {:ok, path} <- active(site_id, key, opts[:store]),
         :ok <- File.mkdir_p(Path.dirname(path)) do
      part = "#{path}.#{System.unique_integer([:positive])}.part"

      with {:error, _reason} = error <- copy(source, part, path) do
        File.rm(part)
        error
      end
    end
  end

  @impl true
  def head(site_id, key, opts) do
    with {:ok, path} <- active(site_id, key, opts[:store]),
         {:ok, %{size: size}} <- regular(path),
         do: {:ok, size}
  end

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def stream(site_id, key, opts) do
    with {:ok, path} <- path(site_id, key, opts) do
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
  def delete(site_id, key, opts) do
    with {:ok, path} <- active(site_id, key, opts[:store]) do
      case File.rm(path) do
        {:error, :enoent} -> :ok
        result -> result
      end
    end
  end

  @doc """
  The file of `key` on this server's disk, for a caller that sends it itself: `{:ok, path}` of
  a regular file, `{:error, :not_found}`, or `{:error, :not_own_file}` for a key outside the
  site's folder.
  """
  @spec path(String.t(), String.t(), keyword()) :: {:ok, Path.t()} | {:error, atom()}
  def path(site_id, key, opts \\ []) do
    with {:ok, path} <- active(site_id, key, opts[:store]),
         {:ok, _stat} <- regular(path),
         do: {:ok, path}
  end

  defp regular(path) do
    case File.stat(path) do
      {:ok, %{type: :regular} = stat} -> {:ok, stat}
      {:ok, _not_regular} -> {:error, :not_found}
      {:error, :enoent} -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp copy(source, part, path) do
    with {:ok, _bytes} <- File.copy(source, part), do: File.rename(part, path)
  end

  defp active(site_id, key, nil) do
    with [^site_id, "media", _rest] <- String.split(key, "/", parts: 3),
         {:ok, %{active: path}} <- Media.storage_paths("/uploads/" <> key, site_id) do
      {:ok, path}
    else
      _outside -> {:error, :not_own_file}
    end
  end

  defp active(site_id, key, store) do
    with root when is_binary(root) and root != "" <- store[:root],
         true <- String.match?(key, ~r/\A[A-Za-z0-9._\/-]+\z/),
         {:ok, ^key} <- Path.safe_relative(key),
         [^site_id, rest] when rest != "" <- String.split(key, "/", parts: 2) do
      {:ok, Path.join(Path.expand(root), key)}
    else
      _outside -> {:error, :not_own_file}
    end
  end
end
