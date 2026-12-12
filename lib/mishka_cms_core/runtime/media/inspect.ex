# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Inspect do
  @moduledoc """
  The libvips side of the media library. Every function here that opens a picture runs inside a
  peer BEAM started by `MishkaCmsCore.Isolated.run/4`, never in the server: a malformed file that
  crashes libvips ends the peer, and every site keeps serving.

  The peer starts no application and loads no configuration, so everything a function needs comes
  in as an argument, and each one first calls `allow_loaders!/1`: libvips picks its loader from a
  file's bytes, not from its name, so the allowed list is what decides which decoders a crafted
  file can reach.

  ## Loaders

  `allow_loaders!/1` is the one list of picture loaders, used by the upload step, the share cards
  and the site icons (`MishkaCmsCore.Runtime.ShareCard`), and set once in the server BEAM when the
  application starts (`MishkaCmsCore.Runtime.Media.allow_loaders!/1`):

    * `:picture`: JPEG, PNG, WebP and GIF
    * `:logo`: the same and SVG, for a share card or a home-screen icon that draws a site's logo;
      only ever set inside a peer
  """

  @picture_loaders [:jpeg, :png, :webp, :gif]

  @typedoc "Which loaders `allow_loaders!/1` leaves on."
  @type loaders :: :picture | :logo

  @doc """
  Blocks every libvips loader but the ones `kind` names. Each call replaces the one before, for the
  whole operating-system process it runs in.

      :ok = allow_loaders!(:picture)
  """
  @spec allow_loaders!(loaders()) :: :ok
  def allow_loaders!(:picture), do: :ok = Vix.Vips.allow_loaders(@picture_loaders)
  def allow_loaders!(:logo), do: :ok = Vix.Vips.allow_loaders([:svg | @picture_loaders])
end
