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

    * `:picture`: JPEG, PNG, WebP, GIF and AVIF (the HEIF loader); a HEIC photo is refused by its
      extension before this, since the precompiled libvips that `vix` ships has no HEVC decoder
    * `:logo`: the same and SVG, for a share card or a home-screen icon that draws a site's logo;
      only ever set inside a peer

  ## An upload

  `read/2` opens an uploaded picture once, right after its first bytes passed
  `MishkaCmsCore.Runtime.FileSignature`, and answers what the row stores about it: its
  `dimensions`, the size a browser shows it at (a photo whose EXIF says to turn it is measured
  turned). Only the header is read for that, so a picture over the pixel limit is refused before a
  single pixel is decoded.

  It then scans the metadata (`Image.Privacy.scan/1`) and, by the site's `media.privacy` setting,
  rewrites the file in place without what it gives away. Rewriting re-encodes the picture, so a
  file is rewritten only when it carries something to remove; anything else is stored byte for
  byte. A rewrite is written beside the upload and renamed over it, so a failed one never leaves a
  half-written file.

    * `"remove_sensitive"` (the default): the GPS position, camera and lens serial numbers,
      tracking identifiers and hidden data (an EXIF thumbnail, bytes after the end of the picture)
      are removed; the rest of the metadata, the colour profile and the orientation stay
    * `"strip_all"`: every metadata block is removed; the pixels are first turned as the EXIF
      orientation says and moved into sRGB, so the picture looks the same without them
    * `"keep"`: the file is stored as it came

  The scan does not read a camera maker's own block (maker notes); only `"strip_all"` removes it.

  Options, given by the server since the peer reads no configuration:

    * `:max_pixels`: the most pixels a picture may have, every frame of an animation counted (a
      browser decodes them all); default `250_000_000`
    * `:privacy`: one of the modes above; default `"remove_sensitive"`
    * `:suffix`: the file's extension (`".jpg"`), which a rewrite is written as; the upload's own
      path may have none
  """

  @picture_loaders [:jpeg, :png, :webp, :gif, :heif]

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

  @typedoc """
  What `read/2` found in an upload: `dimensions` in the shape the row stores it, a `placeholder`
  (a 16 pixel wide WebP as a `data:` URI, to show while the picture loads) and its
  `dominant_color` (`"#rrggbb"`), both `nil` when the pixels cannot be read; and `privacy`,
  the `media.privacy` mode it was read under, the kinds of `Image.Privacy.Finding` the file
  carried (`found`), the ones taken out of it (`removed`) and whether it was rewritten. `privacy` is for the editor's message only and is never
  stored.
  """
  @type facts :: %{
          dimensions: %{width: pos_integer(), height: pos_integer(), unit: String.t()},
          placeholder: String.t() | nil,
          dominant_color: String.t() | nil,
          privacy: %{
            mode: privacy(),
            found: [atom()],
            removed: [atom()],
            rewritten?: boolean()
          }
        }

  @typedoc "The `media.privacy` setting's values."
  @type privacy :: String.t()

  @sensitive [:location, :device_id, :tracking_id, :hidden_data]

  @removable_sources [:iptc, :exif, :xmp, :png_text]

  @metadata_fields ["exif-data", "xmp-data", "iptc-data", "jpeg-thumbnail-data"]

  @lossy_suffixes [".jpg", ".jpeg", ".webp", ".avif"]

  @look_size 64

  @unbounded 10_000_000

  @placeholder_size 16

  @typedoc "Why `read/2` refused a picture."
  @type refusal ::
          :unreadable
          | {:not_cleaned, [atom()]}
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
  picture, `{:too_many_pixels, %{width:, height:, frames:, max:}}` for one over `:max_pixels`,
  `{:not_cleaned, kinds}` for one that carries `kinds` the setting removes but could not be
  rewritten without them.
  """
  @spec read(Path.t(), keyword()) :: {:ok, facts()} | {:error, refusal()}
  def read(path, opts \\ []) do
    :ok = allow_loaders!(:picture)

    with {:ok, image} <- open(path),
         dimensions = shown_size(image),
         frames = frames(image),
         :ok <- within_limit(dimensions, frames, Keyword.get(opts, :max_pixels, @max_pixels)),
         {:ok, findings} <- scan(path),
         mode = Keyword.get(opts, :privacy, "remove_sensitive"),
         {:ok, privacy} <-
           clean(path, image, findings, mode, {frames, Keyword.get(opts, :suffix)}) do
      {:ok,
       Map.merge(%{dimensions: dimensions, privacy: Map.put(privacy, :mode, mode)}, look(path))}
    end
  end

  # A tiny WebP to show while the picture loads, and its main colour, from one small thumbnail of
  # the stored file (libvips shrinks a JPEG or WebP as it decodes it), held in memory since a
  # thumbnail streamed from a file can be read only once. A file cut short leaves both empty. Pixels that cannot be read
  # leave both empty; the picture itself is still taken.
  defp look(path) do
    with {:ok, streamed} <-
           Vix.Vips.Operation.thumbnail(path, @look_size, "fail-on": :VIPS_FAIL_ON_TRUNCATED),
         {:ok, thumb} <- Vix.Vips.Image.copy_memory(streamed),
         {:ok, [r, g, b | _alpha]} <- Image.dominant_color(thumb),
         {:ok, tiny} <- Image.thumbnail(thumb, @placeholder_size),
         {:ok, webp} <-
           Image.write(tiny, :memory, suffix: ".webp", quality: 50, strip_metadata: true) do
      %{
        placeholder: "data:image/webp;base64," <> Base.encode64(webp),
        dominant_color: hex([r, g, b])
      }
    else
      _unreadable -> %{placeholder: nil, dominant_color: nil}
    end
  end

  defp hex(rgb), do: "#" <> Base.encode16(:erlang.list_to_binary(rgb), case: :lower)

  defp open(path, opts \\ []) do
    case Image.open(path, opts) do
      {:ok, image} -> {:ok, image}
      {:error, _reason} -> {:error, :unreadable}
    end
  end

  defp scan(path) do
    case Image.Privacy.scan(path) do
      {:ok, findings} -> {:ok, findings}
      {:error, _reason} -> {:error, :unreadable}
    end
  end

  defp clean(_path, _image, findings, "keep", _file),
    do: {:ok, %{found: kinds(findings), removed: [], rewritten?: false}}

  defp clean(path, image, findings, "strip_all", file) do
    case findings != [] or metadata?(image) do
      true -> rewrite(path, findings, findings, :strip, file)
      false -> {:ok, %{found: [], removed: [], rewritten?: false}}
    end
  end

  defp clean(path, _image, findings, _remove_sensitive, file) do
    case Enum.filter(findings, &(&1.kind in @sensitive)) do
      [] -> {:ok, %{found: kinds(findings), removed: [], rewritten?: false}}
      sensitive -> rewrite(path, findings, sensitive, :remove, file)
    end
  end

  defp rewrite(path, findings, removed, how, {frames, suffix}) do
    with {:ok, image} <- open(path, pages(frames)),
         {:ok, image} <- without(image, removed, how, frames),
         {:ok, bytes} <- Image.write(image, :memory, write_options(suffix, how)),
         :ok <- File.write(path <> ".clean", bytes),
         :ok <- File.rename(path <> ".clean", path) do
      {:ok, %{found: kinds(findings), removed: kinds(removed), rewritten?: true}}
    else
      _not_written ->
        File.rm(path <> ".clean")
        {:error, {:not_cleaned, kinds(removed)}}
    end
  end

  defp without(image, removed, :remove, _frames),
    do: Image.Privacy.remove(image, Enum.filter(removed, &(&1.source in @removable_sources)))

  defp without(image, _removed, :strip, 1) do
    with {:ok, image} <- srgb(image),
         {:ok, {image, _flags}} <- Image.autorotate(image) do
      {:ok, image}
    end
  end

  defp without(image, _removed, :strip, _animation), do: srgb(image)

  defp srgb(image) do
    case Vix.Vips.Image.header_value(image, "icc-profile-data") do
      {:ok, _profile} -> Vix.Vips.Operation.icc_transform(image, "srgb", embedded: true)
      {:error, _none} -> {:ok, image}
    end
  end

  defp write_options(suffix, how) do
    quality = if suffix in @lossy_suffixes, do: [quality: 92], else: []
    [suffix: suffix, strip_metadata: how == :strip] ++ quality
  end

  defp pages(1), do: []
  defp pages(_animation), do: [pages: :all]

  defp metadata?(image) do
    case Vix.Vips.Image.header_field_names(image) do
      {:ok, names} -> Enum.any?(names, &(&1 in @metadata_fields))
      {:error, _unreadable} -> false
    end
  end

  defp kinds(findings), do: findings |> Enum.map(& &1.kind) |> Enum.uniq()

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

  @typedoc "One variant file `variants/4` wrote."
  @type variant_file :: %{
          name: atom(),
          bytes: non_neg_integer(),
          width: pos_integer(),
          height: pos_integer()
        }

  @doc """
  Writes the named variants `specs` (`[{name, spec}]`, see
  `MishkaCmsCore.Runtime.Media.Derivatives`) of the picture at `source` into `dir`, as
  `<name>.<format>`. Runs inside `MishkaCmsCore.Isolated.run/4`.

  The header is read first: a picture over `:max_pixels` (opts) is `{:error, :too_many_pixels}`
  before any pixel is decoded, and one libvips cannot open is `{:error, :unreadable}`. An
  animation gets only its `fit: :cover` variants, from its first frame. Each file is written as
  `<name>.<format>.part` and renamed.
  """
  @spec variants(Path.t(), Path.t(), [{atom(), keyword()}], keyword()) ::
          {:ok, [variant_file()]} | {:error, :unreadable | :too_many_pixels | term()}
  def variants(source, dir, specs, opts \\ []) do
    :ok = allow_loaders!(:picture)

    with {:ok, image} <- open(source),
         frames = frames(image),
         :ok <-
           size_allowed(shown_size(image), frames, Keyword.get(opts, :max_pixels, @max_pixels)),
         :ok <- File.mkdir_p(dir) do
      specs
      |> Enum.filter(fn {_name, spec} -> frames == 1 or spec[:fit] == :cover end)
      |> write_variants(source, dir)
    end
  end

  defp size_allowed(dimensions, frames, max) do
    case within_limit(dimensions, frames, max) do
      :ok -> :ok
      {:error, {:too_many_pixels, _size}} -> {:error, :too_many_pixels}
    end
  end

  defp write_variants(specs, source, dir) do
    Enum.reduce_while(specs, {:ok, []}, fn {name, spec}, {:ok, written} ->
      case write_variant(source, Path.join(dir, "#{name}.#{format(spec)}"), spec) do
        {:ok, file} -> {:cont, {:ok, [Map.put(file, :name, name) | written]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> then(fn
      {:ok, written} -> {:ok, Enum.reverse(written)}
      failed -> failed
    end)
  end

  defp write_variant(source, target, spec) do
    with {:ok, image} <-
           Vix.Vips.Operation.thumbnail(source, spec[:width], thumbnail_options(spec)),
         {:ok, bytes} <- Image.write(image, :memory, write_options(spec)),
         :ok <- File.write(target <> ".part", bytes),
         :ok <- File.rename(target <> ".part", target) do
      {:ok, %{bytes: byte_size(bytes), width: Image.width(image), height: Image.height(image)}}
    else
      {:error, reason} ->
        File.rm(target <> ".part")
        {:error, reason}
    end
  end

  # libvips turns the picture as its EXIF says and shrinks a JPEG or WebP as it decodes it.
  defp thumbnail_options(spec) do
    box =
      case spec[:fit] do
        :cover -> [height: spec[:height] || spec[:width], crop: :VIPS_INTERESTING_CENTRE]
        _inside -> [height: spec[:height] || @unbounded]
      end

    size = if spec[:enlarge], do: :VIPS_SIZE_BOTH, else: :VIPS_SIZE_DOWN
    box ++ [size: size, "export-profile": "srgb", "fail-on": :VIPS_FAIL_ON_TRUNCATED]
  end

  defp write_options(spec) do
    [suffix: "." <> format(spec), quality: spec[:quality] || 80, strip_metadata: true]
  end

  defp format(spec), do: spec |> Keyword.get(:format, :webp) |> to_string()
end
