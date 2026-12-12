# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Pictures do
  @moduledoc """
  Real pictures for a test that uploads one, for the core and for any extension that stores files
  through `MishkaCmsCore.Runtime.Media`.

  An upload is opened in a peer (`MishkaCmsCore.Runtime.Media.Inspect`) and refused when libvips
  cannot read it, so the bytes must be a whole picture, not only a signature. Each function here
  answers the bytes of one; write them where the test stages its upload.

      File.write!(path, Pictures.jpeg(4000, 3000, gps: true, serials: true))

  The pictures are drawn with libvips in the caller's BEAM: test code only, never a server path.

  ## The ones an attack or a phone sends

    * `jpeg/3` with `gps: true`, `artist: "..."`, `serials: true` and `thumbnail: true` is a
      phone photo that gives away where it was taken, who took it and with which camera, and carries
      a second copy of itself; `orientation: 6` is one stored on its side; `icc: :p3` a Display P3
      photo
    * `huge_png/2` is a few dozen bytes whose header declares any canvas, 60000 x 60000 for one
    * `gif/3` with `frames: n` is an animation
    * `heic/0` is an iPhone photo
  """

  alias Vix.Vips.{MutableImage, Operation}

  @heic Base.decode64!(
          """
          AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAABw21ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBpY3QA
          AAAAAAAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAAADnBpdG0AAAAAAAEAAAA4aWlu
          ZgAAAAAAAgAAABVpbmZlAgAAAAABAABodmMxAAAAABVpbmZlAgAAAQACAABFeGlmAAAAABppcmVmAAAAAAAAAA5jZHNj
          AAIAAQABAAAA5mlwcnAAAADFaXBjbwAAABNjb2xybmNseAACAAIABoAAAAAMY2xsaQDLAEAAAAAUaXNwZQAAAAAAAAAQ
          AAAAEAAAAAlpcm90AAAAABBwaXhpAAAAAAMICAgAAABxaHZjQwEDcAAAALAAAAAAAB7wAPz9+PgAAAsDoAABABdAAQwB
          //8DcAAAAwCwAAADAAADAB5wJKEAAQAjQgEBA3AAAAMAsAAAAwAAAwAeoBQgQcCTDOIe5FlU3AgIGAKiAAEACUQBwGFy
          yEBTJAAAABlpcG1hAAAAAAAAAAEAAQaBAgMFhoQAAAAsaWxvYwAAAABEAAACAAEAAAABAAACqQAAAEgAAgAAAAEAAAH3
          AAAAsgAAAAFtZGF0AAAAAAAAAQoAAAAGRXhpZgAATU0AKgAAAAgABQESAAMAAAABAAEAAAEaAAUAAAABAAAASgEbAAUA
          AAABAAAAUgEoAAMAAAABAAIAAIdpAAQAAAABAAAAWgAAAAAAAABIAAAAAQAAAEgAAAABAAaQAAAHAAAABDAyMTCRAQAH
          AAAABAECAwCgAAAHAAAABDAxMDCgAQADAAAAAf//AACgAgAEAAAAAQAAABCgAwAEAAAAAQAAABAAAAAAAAAARCgBr6Ly
          RoF8xfAj//4SPsvfAP1f/cnyPqvwv8JM90yyZ/o+g2D/0k1pFZa5yx6t2fDv0u6r9PyXon7xJr13rNvVgkfg
          """,
          ignore: :whitespace
        )

  @color [200, 120, 40]

  @doc """
  A `width` x `height` JPEG. Options, each off by default:

    * `gps: true`: an EXIF GPS position
    * `artist: name`: the EXIF artist
    * `serials: true`: the camera body and lens serial numbers
    * `thumbnail: true`: an EXIF thumbnail
    * `orientation: n`: the EXIF orientation, `6` for a photo stored turned a quarter
    * `icc: :p3`: pixels in Display P3, with the profile embedded
  """
  @spec jpeg(pos_integer(), pos_integer(), keyword()) :: binary()
  def jpeg(width \\ 64, height \\ 48, opts \\ []) do
    width
    |> Image.new!(height, color: @color)
    |> p3(opts[:icc])
    |> tagged(opts)
    |> Image.write!(:memory, suffix: ".jpg", quality: 90)
  end

  @doc "A `width` x `height` PNG of one `color:` (`[r, g, b]`), see-through when `alpha: true`."
  @spec png(pos_integer(), pos_integer(), keyword()) :: binary()
  def png(width \\ 64, height \\ 48, opts \\ []) do
    width |> Image.new!(height, color: color(opts)) |> Image.write!(:memory, suffix: ".png")
  end

  @doc """
  A `width` x `height` WebP of the given `kind`: `:lossy` (a `VP8` chunk), `:lossless`
  (`VP8L`), `:extended` (`VP8X`, here because it has an alpha band) or `:animated` (`frames:`
  frames, default 3). `:lossy` and `:animated` take the metadata options of `jpeg/3` too.
  """
  @spec webp(pos_integer(), pos_integer(), :lossy | :lossless | :extended | :animated, keyword()) ::
          binary()
  def webp(width \\ 64, height \\ 48, kind \\ :lossy, opts \\ [])

  def webp(width, height, :lossy, opts),
    do:
      width
      |> Image.new!(height, color: @color)
      |> tagged(opts)
      |> Image.write!(:memory, suffix: ".webp")

  def webp(width, height, :lossless, _opts) do
    {:ok, webp} =
      Operation.webpsave_buffer(Image.new!(width, height, color: @color),
        lossless: true,
        keep: []
      )

    webp
  end

  def webp(width, height, :extended, _opts) do
    width
    |> Image.new!(height, color: @color ++ [128], bands: 4)
    |> Image.write!(:memory, suffix: ".webp")
  end

  def webp(width, height, :animated, opts) do
    width
    |> animation(height, Keyword.get(opts, :frames, 3))
    |> tagged(opts)
    |> Image.write!(:memory, suffix: ".webp")
  end

  @doc "A `width` x `height` GIF, an animation of `frames:` frames (default 1)."
  @spec gif(pos_integer(), pos_integer(), keyword()) :: binary()
  def gif(width \\ 64, height \\ 48, opts \\ []) do
    width
    |> animation(height, Keyword.get(opts, :frames, 1))
    |> Image.write!(:memory, suffix: ".gif")
  end

  defp animation(width, height, frames) do
    colors = Stream.cycle([[255, 0, 0], [0, 160, 0], [0, 0, 255]]) |> Enum.take(frames)

    {:ok, strip} =
      colors |> Enum.map(&Image.new!(width, height, color: &1)) |> Operation.arrayjoin(across: 1)

    {:ok, animation} =
      Image.mutate(strip, fn image ->
        :ok = MutableImage.set(image, "page-height", :gint, height)
        MutableImage.set(image, "delay", :VipsArrayInt, List.duplicate(100, frames))
      end)

    animation
  end

  @doc "A `width` x `height` AVIF."
  @spec avif(pos_integer(), pos_integer()) :: binary()
  def avif(width \\ 64, height \\ 48),
    do: width |> Image.new!(height, color: @color) |> Image.write!(:memory, suffix: ".avif")

  @doc "A 16 x 16 HEIC, as an iPhone takes it (HEVC inside an ISO `ftyp heic` box)."
  @spec heic() :: binary()
  def heic, do: @heic

  @doc """
  A PNG whose header declares a `width` x `height` canvas, in a few dozen bytes: what a crafted
  upload sends to make every browser that shows it decode billions of pixels.
  """
  @spec huge_png(pos_integer(), pos_integer()) :: binary()
  def huge_png(width \\ 60_000, height \\ 60_000) do
    header = <<width::32, height::32, 8, 2, 0, 0, 0>>
    data = <<120, 156, 99, 0, 0, 0, 2, 0, 1>>

    <<137, 80, 78, 71, 13, 10, 26, 10>> <>
      chunk("IHDR", header) <> chunk("IDAT", data) <> chunk("IEND", "")
  end

  defp chunk(type, data),
    do: <<byte_size(data)::32, type::binary, data::binary, :erlang.crc32(type <> data)::32>>

  defp color(opts) do
    color = Keyword.get(opts, :color, @color)
    if opts[:alpha], do: color ++ [128], else: color
  end

  defp p3(image, :p3) do
    {:ok, p3} = Operation.icc_transform(image, "p3")
    p3
  end

  defp p3(image, _srgb), do: image

  defp tagged(image, opts) do
    {:ok, tagged} = Image.mutate(image, fn mutable -> Enum.each(opts, &put(mutable, &1)) end)
    tagged
  end

  defp put(image, {:gps, true}) do
    :ok = MutableImage.set(image, "exif-ifd3-GPSLatitudeRef", :gchararray, "N")
    :ok = MutableImage.set(image, "exif-ifd3-GPSLatitude", :gchararray, "52/1 31/1 0/1")
    :ok = MutableImage.set(image, "exif-ifd3-GPSLongitudeRef", :gchararray, "E")
    :ok = MutableImage.set(image, "exif-ifd3-GPSLongitude", :gchararray, "13/1 24/1 0/1")
  end

  defp put(image, {:artist, name}),
    do: :ok = MutableImage.set(image, "exif-ifd0-Artist", :gchararray, name)

  defp put(image, {:serials, true}) do
    :ok = MutableImage.set(image, "exif-ifd2-BodySerialNumber", :gchararray, "SN-0451-7782")
    :ok = MutableImage.set(image, "exif-ifd2-LensSerialNumber", :gchararray, "LN-9931")
  end

  defp put(image, {:thumbnail, true}) do
    thumbnail = 8 |> Image.new!(6, color: @color) |> Image.write!(:memory, suffix: ".jpg")
    :ok = MutableImage.set(image, "jpeg-thumbnail-data", :VipsBlob, thumbnail)
  end

  defp put(image, {:orientation, value}),
    do: :ok = MutableImage.set(image, "orientation", :gint, value)

  defp put(_image, _other), do: :ok
end
