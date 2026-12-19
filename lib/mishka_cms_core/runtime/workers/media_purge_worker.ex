# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Workers.MediaPurgeWorker do
  @moduledoc """
  Purges one superseded or permanently deleted object version on the media queue: the original
  and every variant name. Insert the job in the same transaction as the write, so a rollback
  retains both the row and its bytes. A job does nothing while a row still owns the version
  (`MishkaCmsCore.Runtime.Media.Storage.owned?/3`), and deleting a key twice is safe, so a late
  or repeated job cannot remove a file in use.

  A job for a provider whose plugin was removed fails with `:unknown_provider`, is retried up to
  the queue's limit and then discarded, leaving its objects in the store.

  ## After a purge

  A job that removed a version fires `"cms_core:media:after_purge"` (the name
  `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.event_name/2` gives `:purge`), with
  `%{id:, site_id:, storage_provider:, storage_key:}`, `id` `nil` for an object stored before its
  row was written, and `meta: %{site_id:}`. A job that found the version still owned fires nothing.

  ## Telemetry

    * `[:mishka_cms, :media, :purge, :start | :stop | :exception]`, a span around each job.
      Metadata: `:site_id` and `:provider`; `:stop` adds `:outcome`: `:purged`, `:owned` (a row
      still holds the version), `:invalid_object` or the error's reason. Each delete
      inside it is a `[:mishka_cms, :media, :storage]` span of its own
      (`MishkaCmsCore.Runtime.Media.Provider`).
  """
  use Oban.Worker, queue: :media

  require Ash.Query

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider, Storage}
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  @event [:mishka_cms, :media, :purge]

  defp job(file, opts \\ []),
    do: new(Map.take(file, [:id, :site_id, :storage_provider, :storage_key]), opts)

  @doc """
  Queues the purge of every remote version of `site_id`, archived ones too. A site deletion
  cascades past the media actions, so run it in the deletion transaction, while the site still
  owns the keys.
  """
  @spec enqueue_site(String.t()) :: :ok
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

  @doc """
  Queues the purge of one version: `file` has `:site_id`, `:storage_provider`, `:storage_key` and,
  for a row that existed, `:id`. `opts` are `Oban.Job.new/2`'s, such as `:schedule_in`.
  """
  @spec enqueue(map(), keyword()) :: :ok | {:error, term()}
  def enqueue(file, opts \\ []) do
    case file |> job(opts) |> Oban.insert() do
      {:ok, _job} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @impl true
  def perform(%Oban.Job{
        args: %{"site_id" => site, "storage_provider" => id, "storage_key" => key} = args
      }) do
    meta = %{site_id: site, provider: id}

    :telemetry.span(@event, meta, fn ->
      result = run(site, id, key, args["id"])
      {answer(result), Map.put(meta, :outcome, outcome(result))}
    end)
  end

  defp run(site, id, key, media_id) do
    with {:ok, ^site} <- Ecto.UUID.cast(site),
         {:ok, ^key} <- Ecto.UUID.cast(key),
         true <- id != "local",
         false <- Storage.owned?(site, key, media_id),
         {:ok, provider} <- Provider.fetch(id),
         :ok <- purge(provider, %{site_id: site, storage_key: key}) do
      purged(%{id: media_id, site_id: site, storage_provider: id, storage_key: key})
    else
      true -> :owned
      {:error, _reason} = error -> error
      _invalid -> :invalid_object
    end
  end

  defp purged(file) do
    MishkaInstaller.Event.Hook.call(PluginHook.event_name(Media, :purge), file,
      meta: %{site_id: file.site_id},
      return: false
    )

    :purged
  end

  defp answer(:invalid_object), do: {:cancel, :invalid_object}
  defp answer({:error, _reason} = error), do: error
  defp answer(_done), do: :ok

  defp outcome({:error, reason}) when is_atom(reason), do: reason
  defp outcome({:error, _reason}), do: :error
  defp outcome(done), do: done

  defp purge(provider, file) do
    names = ["original" | Enum.map(Derivatives.variants(), &Derivatives.filename/1)]

    Enum.reduce_while(names, :ok, fn name, :ok ->
      case Provider.delete(provider, file.site_id, Storage.key(file, name)) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
