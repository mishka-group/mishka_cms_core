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

    * `:picture`: JPEG, PNG, WebP, GIF, and AVIF and HEIC (the HEIF loader)
    * `:logo`: the same and SVG, for a share card or a home-screen icon that draws a site's logo;
      only ever set inside a peer

  ## AVIF and HEIC

  libvips reads both through libheif, and which codecs that build carries differs per system: the
  precompiled libvips `vix` ships decodes AV1 (AVIF) but not HEVC (HEIC), a distribution's libvips
  may decode both, or neither. `decodes?/1` asks this process's libvips, by decoding a few hundred
  bytes made for each codec (`sample/1`), so an upload is answered by what the machine it runs on
  can do, never by a list. A HEIC photo it can decode is stored as a JPEG, which every browser
  shows; one it cannot is `{:error, {:no_decoder, :heic}}`, and so is an AVIF without AV1.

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
  whole operating-system process it runs in; a call for the list already set changes nothing, so a
  function run inline in a test suite (`MishkaCmsCore.Isolated`) never leaves the server's list
  half set while another one opens a file.

      :ok = allow_loaders!(:picture)
  """
  @spec allow_loaders!(loaders()) :: :ok
  def allow_loaders!(kind) do
    case :persistent_term.get({__MODULE__, :loaders}, nil) do
      ^kind ->
        :ok

      _other ->
        :ok = block_loaders!(kind)
        :persistent_term.put({__MODULE__, :loaders}, kind)
    end
  end

  defp block_loaders!(:picture), do: :ok = Vix.Vips.allow_loaders(@picture_loaders)
  defp block_loaders!(:logo), do: :ok = Vix.Vips.allow_loaders([:svg | @picture_loaders])

  @typedoc """
  What `read/2` found in an upload: `dimensions` in the shape the row stores it (with `frames`
  for an animation), a `placeholder`
  (a 16 pixel wide WebP as a `data:` URI, to show while the picture loads) and its
  `dominant_color` (`"#rrggbb"`), both `nil` when the pixels cannot be read; and `privacy`,
  the `media.privacy` mode it was read under, the kinds of `Image.Privacy.Finding` the file
  carried (`found`), the ones taken out of it (`removed`) and whether it was rewritten. `privacy` is for the editor's message only and is never
  stored. `converted`, only for a HEIC, is the extension the picture was rewritten as.
  """
  @type facts :: %{
          optional(:converted) => String.t(),
          dimensions: %{
            required(:width) => pos_integer(),
            required(:height) => pos_integer(),
            required(:unit) => String.t(),
            optional(:frames) => pos_integer()
          },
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
          | {:no_decoder, codec()}
          | {:not_cleaned, [atom()]}
          | {:too_many_pixels,
             %{
               width: pos_integer(),
               height: pos_integer(),
               frames: pos_integer(),
               max: pos_integer()
             }}

  @max_pixels 250_000_000

  @typedoc "A codec libheif may or may not carry: AV1 for AVIF, HEVC for HEIC."
  @type codec :: :avif | :heic

  @heif_suffixes %{".avif" => :avif, ".heic" => :heic, ".heif" => :heic}

  @browser_suffixes [".heic", ".heif"]

  @samples %{
    avif:
      Base.decode64!(
        """
        AAAAHGZ0eXBhdmlmAAAAAG1pZjFhdmlmbWlhZgAAANZtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABwaWN0AAAAAAAA
        AAAAAAAAAAAAACJpbG9jAAAAAERAAAEAAQAAAAAA+gABAAAAAAAAACQAAAAjaWluZgAAAAAAAQAAABVpbmZlAgAA
        AAABAABhdjAxAAAAAA5waXRtAAAAAAABAAAAVmlwcnAAAAA4aXBjbwAAAAxhdjFDgQAMAAAAABRpc3BlAAAAAAAA
        AAIAAAACAAAAEHBpeGkAAAAAAwgICAAAABZpcG1hAAAAAAAAAAEAAQOBAgMAAAAsbWRhdBIACggYADaICGg0IDIW
        GUeHhiGAAGgAAJBAyRuo2leTCS/owA==
        """,
        ignore: :whitespace
      ),
    heic:
      Base.decode64!(
        """
        AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAABw21ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBp
        Y3QAAAAAAAAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAAADnBpdG0AAAAAAAEA
        AAA4aWluZgAAAAAAAgAAABVpbmZlAgAAAAABAABodmMxAAAAABVpbmZlAgAAAQACAABFeGlmAAAAABppcmVmAAAA
        AAAAAA5jZHNjAAIAAQABAAAA5mlwcnAAAADFaXBjbwAAABNjb2xybmNseAACAAIABoAAAAAMY2xsaQDLAEAAAAAU
        aXNwZQAAAAAAAAAQAAAAEAAAAAlpcm90AAAAABBwaXhpAAAAAAMICAgAAABxaHZjQwEDcAAAALAAAAAAAB7wAPz9
        +PgAAAsDoAABABdAAQwB//8DcAAAAwCwAAADAAADAB5wJKEAAQAjQgEBA3AAAAMAsAAAAwAAAwAeoBQgQcCTDOIe
        5FlU3AgIGAKiAAEACUQBwGFyyEBTJAAAABlpcG1hAAAAAAAAAAEAAQaBAgMFhoQAAAAsaWxvYwAAAABEAAACAAEA
        AAABAAACqQAAAEgAAgAAAAEAAAH3AAAAsgAAAAFtZGF0AAAAAAAAAQoAAAAGRXhpZgAATU0AKgAAAAgABQESAAMA
        AAABAAEAAAEaAAUAAAABAAAASgEbAAUAAAABAAAAUgEoAAMAAAABAAIAAIdpAAQAAAABAAAAWgAAAAAAAABIAAAA
        AQAAAEgAAAABAAaQAAAHAAAABDAyMTCRAQAHAAAABAECAwCgAAAHAAAABDAxMDCgAQADAAAAAf//AACgAgAEAAAA
        AQAAABCgAwAEAAAAAQAAABAAAAAAAAAARCgBr6LyRoF8xfAj//4SPsvfAP1f/cnyPqvwv8JM90yyZ/o+g2D/0k1p
        FZa5yx6t2fDv0u6r9PyXon7xJr13rNvVgkfg
        """,
        ignore: :whitespace
      )
  }

  @doc """
  A whole picture of a few hundred bytes encoded with `codec`: a 2 x 2 AVIF, or a 16 x 16 HEIC as
  an iPhone writes it. What `decodes?/1` decodes, and what a test can upload.
  """
  @spec sample(codec()) :: binary()
  def sample(codec), do: Map.fetch!(@samples, codec)

  @doc """
  Whether the libvips of this operating-system process decodes the pixels of `codec`: it decodes
  `sample/1` and says whether that worked. Opening a file is not enough, since libheif reads the
  header of a picture whose codec it lacks. Runs where libvips may: in a peer, or in a test.
  """
  @spec decodes?(codec()) :: boolean()
  def decodes?(codec) do
    with {:ok, image} <- Vix.Vips.Image.new_from_buffer(sample(codec)),
         {:ok, _pixels} <- Vix.Vips.Image.copy_memory(image) do
      true
    else
      _no_decoder -> false
    end
  end

  @doc """
  Reads the uploaded picture at `path`. Runs inside `MishkaCmsCore.Isolated.run/4`.

  `{:ok, facts}`, or `{:error, refusal}`: `:unreadable` for a file libvips cannot open as a
  picture, `{:no_decoder, codec}` for an AVIF or HEIC whose codec this libvips does not decode
  (`decodes?/1`), `{:too_many_pixels, %{width:, height:, frames:, max:}}` for one over
  `:max_pixels`, `{:not_cleaned, kinds}` for one that carries `kinds` the setting removes but
  could not be rewritten without them.

  A HEIC photo is rewritten in place as a JPEG once it is under the limit, and its facts carry
  `converted: ".jpg"`, the extension it is stored with; the privacy step then reads the JPEG.
  """
  @spec read(Path.t(), keyword()) :: {:ok, facts()} | {:error, refusal()}
  def read(path, opts \\ []) do
    :ok = allow_loaders!(:picture)
    max = Keyword.get(opts, :max_pixels, @max_pixels)

    with {:ok, image} <- open_upload(path, Keyword.get(opts, :suffix)),
         :ok <- within_limit(shown_size(image), frames(image), max),
         {:ok, image, opts} <- browser_format(path, image, opts) do
      facts(path, image, opts)
    end
  end

  defp facts(path, image, opts) do
    frames = frames(image)
    mode = Keyword.get(opts, :privacy, "remove_sensitive")

    with {:ok, findings} <- scan(path),
         {:ok, privacy} <-
           clean(path, image, findings, mode, {frames, Keyword.get(opts, :suffix)}) do
      facts =
        %{dimensions: dimensions(image, frames), privacy: Map.put(privacy, :mode, mode)}
        |> Map.merge(look(path))
        |> Map.merge(Map.new(Keyword.take(opts, [:converted])))

      {:ok, facts}
    end
  end

  # An AVIF or HEIC opens by its header even when libheif lacks its codec, so its codec is asked
  # once the file is open, or once it failed to.
  defp open_upload(path, suffix) do
    codec = Map.get(@heif_suffixes, suffix)

    case {open(path), codec} do
      {opened, nil} -> opened
      {opened, codec} -> if decodes?(codec), do: opened, else: {:error, {:no_decoder, codec}}
    end
  end

  # No browser but Safari shows a HEIC, so it is stored as the JPEG an iPhone set to "Most
  # Compatible" writes, its metadata kept for the privacy step. The rewrite goes beside the upload
  # and is renamed over it.
  defp browser_format(path, image, opts) do
    case Keyword.get(opts, :suffix) in @browser_suffixes do
      true -> as_jpeg(path, image, opts)
      false -> {:ok, image, opts}
    end
  end

  defp as_jpeg(path, image, opts) do
    with {:ok, bytes} <- Image.write(image, :memory, suffix: ".jpg", quality: 92),
         :ok <- File.write(path <> ".jpg", bytes),
         :ok <- File.rename(path <> ".jpg", path),
         {:ok, jpeg} <- open(path) do
      {:ok, jpeg, Keyword.merge(opts, suffix: ".jpg", converted: ".jpg")}
    else
      _not_written ->
        File.rm(path <> ".jpg")
        {:error, :unreadable}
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

  # An animation's dimensions say how many frames it has, so a page draws it from the original,
  # which keeps the animation its variants do not (`MishkaCmsCore.Runtime.Media.Derivatives`).
  defp dimensions(image, 1), do: shown_size(image)
  defp dimensions(image, frames), do: Map.put(shown_size(image), :frames, frames)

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
