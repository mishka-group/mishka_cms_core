# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PeerProbe do
  @moduledoc """
  Run inside a peer by `MishkaCmsCore.Isolated.run/4`: `open/2` sets a loader list the way the media
  and share card code does, then tries to open each file, so a test sees which decoders a peer
  leaves reachable; `read/2` measures many files in one peer.
  """

  @doc "Whether each of `paths` opens after `allow_loaders!(kind)`, and the applications started."
  @spec open(MishkaCmsCore.Runtime.Media.Inspect.loaders(), [Path.t()]) :: map()
  def open(kind, paths) do
    :ok = MishkaCmsCore.Runtime.Media.Inspect.allow_loaders!(kind)

    %{
      opened: Map.new(paths, &{Path.basename(&1), match?({:ok, _}, Image.open(&1))}),
      applications: Enum.map(Application.started_applications(), &elem(&1, 0))
    }
  end

  @doc "`MishkaCmsCore.Runtime.Media.Inspect.read/2` of each of `paths`, in one peer."
  @spec read([Path.t()], keyword()) :: %{Path.t() => term()}
  def read(paths, opts \\ []),
    do: Map.new(paths, &{&1, MishkaCmsCore.Runtime.Media.Inspect.read(&1, opts)})

  @doc "Stands in for `MishkaCmsCore.Runtime.Media.Inspect.variants/4` and ends the peer at once."
  @spec halt_variants(Path.t(), Path.t(), list(), keyword()) :: no_return()
  def halt_variants(_source, _dir, _specs, _opts), do: :erlang.halt(1)
end
