# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Workers.MediaPurgeWorker do
  @moduledoc """
  Purges one superseded or permanently deleted object version on the media queue. Insert the
  job in the same transaction as the write. A rollback then retains both the row and its bytes.
  Deleting a key twice must be safe.
  """
  use Oban.Worker, queue: :media

  require Ash.Query

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider, Storage}

  defp job(file), do: new(Map.take(file, [:id, :site_id, :storage_provider, :storage_key]))

  # A site deletion cascades past the media actions. Capture the keys in the
  # deletion transaction, while the site still owns them.
  def enqueue_site(site_id) do
    for action <- [:read, :archived] do
      Media
      |> Ash.Query.for_read(action, %{}, tenant: site_id, authorize?: false)
      |> Ash.Query.filter(not is_nil(storage_key))
      |> Ash.Query.select([:id, :site_id, :storage_provider, :storage_key])
      |> Ash.stream!(tenant: site_id, authorize?: false, allow_stream_with: :offset)
      |> Stream.map(&job/1)
      |> Stream.chunk_every(500)
      |> Enum.each(&Oban.insert_all/1)
    end

    :ok
  end

  def enqueue(file) do
    case Oban.insert(job(file)) do
      {:ok, _job} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def perform(%Oban.Job{
        args: %{"site_id" => site, "storage_provider" => id, "storage_key" => key} = args
      }) do
    with {:ok, ^site} <- Ecto.UUID.cast(site),
         {:ok, ^key} <- Ecto.UUID.cast(key),
         true <- id != "local",
         false <- Storage.owned?(site, key, args["id"]),
         {:ok, provider} <- Provider.fetch(id) do
      purge(provider, %{site_id: site, storage_key: key})
    else
      true -> :ok
      {:error, _reason} = error -> error
      _invalid -> {:cancel, :invalid_object}
    end
  end

  defp purge(provider, file) do
    names = ["original" | Enum.map(Derivatives.variants(), &Derivatives.filename/1)]

    Enum.reduce_while(names, :ok, fn name, :ok ->
      case provider.delete(Storage.key(file, name)) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
