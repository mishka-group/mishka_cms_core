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

  ## An upload

  `read/2` opens an uploaded picture once, right after its first bytes passed
  `MishkaCmsCore.Runtime.FileSignature`, and answers what the row stores about it: its
  `dimensions`, the size a browser shows it at (a photo whose EXIF says to turn it is measured
  turned). Only the header is read for that, so a picture over the pixel limit is refused before a
  single pixel is decoded.

  Options, given by the server since the peer reads no configuration:

    * `:max_pixels`: the most pixels a picture may have, every frame of an animation counted (a
      browser decodes them all); default `250_000_000`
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

  @typedoc "What `read/2` found in an upload, in the shape the row stores it."
  @type facts :: %{dimensions: %{width: pos_integer(), height: pos_integer(), unit: String.t()}}

  @typedoc "Why `read/2` refused a picture."
  @type refusal ::
          :unreadable
          | {:too_many_pixels,
             %{
               width: pos_integer(),
               height: pos_integer(),
               frames: pos_integer(),
               max: pos_integer()
             }}

  @max_pixels 250_000_000

  @doc """
  Reads the uploaded picture at `path`. Runs inside `MishkaCmsCore.Isolated.run/4`.

  `{:ok, facts}`, or `{:error, refusal}`: `:unreadable` for a file libvips cannot open as a
  picture, `{:too_many_pixels, %{width:, height:, frames:, max:}}` for one over `:max_pixels`.
  """
  @spec read(Path.t(), keyword()) :: {:ok, facts()} | {:error, refusal()}
  def read(path, opts \\ []) do
    :ok = allow_loaders!(:picture)

    with {:ok, image} <- open(path),
         dimensions = shown_size(image),
         :ok <-
           within_limit(dimensions, frames(image), Keyword.get(opts, :max_pixels, @max_pixels)) do
      {:ok, %{dimensions: dimensions}}
    end
  end

  defp open(path) do
    case Image.open(path) do
      {:ok, image} -> {:ok, image}
      {:error, _reason} -> {:error, :unreadable}
    end
  end

  defp within_limit(%{width: width, height: height}, frames, max)
       when width * height * frames <= max,
       do: :ok

  defp within_limit(%{width: width, height: height}, frames, max),
    do: {:error, {:too_many_pixels, %{width: width, height: height, frames: frames, max: max}}}

  defp frames(image) do
    case Vix.Vips.Image.header_value(image, "n-pages") do
      {:ok, pages} when is_integer(pages) and pages > 1 -> pages
      _one -> 1
    end
  end

  # EXIF orientations 5 to 8 turn the picture a quarter, so a browser shows it the other way round.
  defp shown_size(image) do
    {width, height} = {Image.width(image), Image.height(image)}

    case orientation(image) do
      turned when turned in 5..8 -> %{width: height, height: width, unit: "px"}
      _upright -> %{width: width, height: height, unit: "px"}
    end
  end

  defp orientation(image) do
    case Vix.Vips.Image.header_value(image, "orientation") do
      {:ok, value} -> value
      {:error, _none} -> 1
    end
  end
end
