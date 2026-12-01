# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Plugins.BuilderCanvasPlugin do
  @moduledoc """
  Test plugin: adds a canvas type on `builder:canvases`, as an extension that draws its documents
  another way would.
  """
  use MishkaInstaller.Event.Hook, event: "builder:canvases"

  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{canvases: canvases} = payload),
    do: {:reply, %{payload | canvases: canvases ++ [descriptor()]}}

  def call(payload), do: {:reply, payload}

  @doc "The canvas type it adds."
  @spec descriptor() :: Descriptor.t()
  def descriptor do
    {:ok, canvas} =
      Descriptor.builder(%{key: "sheet", kind: :canvas, label: "Sheet", run: __MODULE__})

    canvas
  end
end
