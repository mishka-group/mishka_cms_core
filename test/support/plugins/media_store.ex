# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.MediaStore do
  @moduledoc "A private store for tests of the media provider contract."
  use MishkaCmsCore.ProviderRegistry, event: "media:providers"

  alias MishkaInstaller.Event.{Event, EventHandler}

  @behaviour MishkaCmsCore.Runtime.Media.Provider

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
  def id, do: "memory"

  @impl true
  def put(key, path, _type) do
    :ets.insert(__MODULE__, {key, File.read!(path)})
    if fun = Process.delete({__MODULE__, :after_put}), do: fun.(), else: :ok
  end

  @impl true
  def head(key) do
    with {:ok, bytes} <- get(key), do: {:ok, byte_size(bytes)}
  end

  @impl true
  def stream(key, opts) do
    with {:ok, bytes} <- get(key) do
      case opts[:range] do
        nil -> {:ok, [bytes]}
        {first, last} -> {:ok, [binary_part(bytes, first, last - first + 1)]}
      end
    end
  end

  @impl true
  def delete(key) do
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
