# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.PeerProbe do
  @moduledoc """
  Run inside a peer by `MishkaCmsCore.Isolated.run/4`: sets a loader list the way the media and
  share card code does, then tries to open each file, so a test sees which decoders a peer leaves
  reachable.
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
end
