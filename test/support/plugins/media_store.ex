# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.MediaStore do
  @moduledoc """
  A private store for tests of the media provider contract. Its objects live in a public ETS
  table, so tasks of a test read them too. `after_put` and `refuse_delete`, set in the calling
  process, let a test act right after a write or make a delete fail.
  """
  use MishkaCmsCore.Runtime.Media.Provider, id: "memory", label: "Memory"

  alias MishkaInstaller.Event.{Event, EventHandler}

  def start! do
    :ets.new(__MODULE__, [:public, :named_table])

    {:ok, _event} =
      Event.write(%{
        name: __MODULE__,
        event: "media:providers",
        extension: :mishka_installer,
        status: :started
      })

    :ok = EventHandler.do_compile("media:providers", :start, false)
  end

  def stop, do: Event.unregister(:name, __MODULE__, false)

  @impl true
  def settings, do: []

  @impl true
  def ready?(_site_id), do: true

  @impl true
  def put(_site_id, key, path, _type, _opts) do
    :ets.insert(__MODULE__, {key, File.read!(path)})
    if fun = Process.delete({__MODULE__, :after_put}), do: fun.(), else: :ok
  end

  @impl true
  def head(_site_id, key, _opts) do
    with {:ok, bytes} <- get(key), do: {:ok, byte_size(bytes)}
  end

  @impl true
  def stream(_site_id, key, opts) do
    with {:ok, bytes} <- get(key) do
      case opts[:range] do
        nil -> {:ok, [bytes]}
        {first, last} -> {:ok, [binary_part(bytes, first, last - first + 1)]}
      end
    end
  end

  @impl true
  def delete(_site_id, key, _opts) do
    if Process.get({__MODULE__, :refuse_delete}) do
      {:error, :unavailable}
    else
      :ets.delete(__MODULE__, key)
      :ok
    end
  end

  def keys, do: Enum.map(:ets.tab2list(__MODULE__), &elem(&1, 0))

  defp get(key) do
    case :ets.lookup(__MODULE__, key) do
      [{^key, bytes}] -> {:ok, bytes}
      [] -> {:error, :not_found}
    end
  end
end
