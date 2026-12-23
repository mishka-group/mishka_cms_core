# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Test.Files do
  @moduledoc """
  The smallest bytes of each kind of file an upload is checked against.

  The media library and a visitor's upload read a file's first bytes
  (`MishkaCmsCore.Runtime.FileSignature`) and refuse one that is not what its name says, so a test
  that uploads `logo.png` has to write something that is a PNG. The media library then opens a
  picture (`MishkaCmsCore.Runtime.Media.Inspect`), so `png/0`, `jpeg/0`, `gif/0` and `webp/0` are
  each a whole 1x1 picture; the others carry the signature of their kind and nothing else, which is
  all the check reads. Pictures of any size and with metadata: `MishkaCmsCore.Test.Pictures`.

  `script/0`, `svg/0` and `html/0` are the files a stored-XSS attack uploads.
  """

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII="
       )

  @doc "A 1x1 PNG."
  @spec png() :: binary()
  def png, do: @png

  @jpeg Base.decode64!(
          "/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAABAAEDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwCzRRRXwR9sf//Z"
        )

  @gif Base.decode64!(
         "R0lGODlhAQABAIAAAExpcch4KCH/C05FVFNDQVBFMi4wAwEAAAAh+QQFAAAAACwAAAAAAQABAAACAkwBADs="
       )

  @webp Base.decode64!(
          "UklGRjoAAABXRUJQVlA4IC4AAADQAQCdASoBAAEAAUAmJaACdLoB+AADsAD+pNf/TSPGkeNI+Yt/84ljqd3aAAAA"
        )

  @doc "A 1x1 JPEG."
  @spec jpeg() :: binary()
  def jpeg, do: @jpeg

  @doc """
  A 1x1 JPEG that carries `text` in a comment segment, so two of them are told apart by their
  bytes. A comment is not sensitive, so an upload stores the file as it is.
  """
  @spec jpeg(String.t()) :: binary()
  def jpeg(text) do
    <<0xFF, 0xD8, rest::binary>> = @jpeg
    <<0xFF, 0xD8, 0xFF, 0xFE, byte_size(text) + 2::16, text::binary, rest::binary>>
  end

  @doc """
  A 1x1 PNG that carries `text` in a `tEXt` chunk, so two of them are told apart by their bytes. A
  text chunk is not sensitive, so an upload stores the file as it is.
  """
  @spec png(String.t()) :: binary()
  def png(text) do
    <<head::binary-size(33), rest::binary>> = @png
    data = "Comment" <> <<0>> <> text
    chunk = <<byte_size(data)::32, "tEXt", data::binary, :erlang.crc32("tEXt" <> data)::32>>
    head <> chunk <> rest
  end

  @doc "A 1x1 GIF."
  @spec gif() :: binary()
  def gif, do: @gif

  @doc "A 1x1 lossy WebP."
  @spec webp() :: binary()
  def webp, do: @webp

  @doc "The start of a PDF."
  @spec pdf() :: binary()
  def pdf, do: "%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n"

  @doc "The start of an MP4."
  @spec mp4() :: binary()
  def mp4, do: <<0, 0, 0, 24, "ftypisom", 0, 0, 2, 0, "isomiso2">>

  @doc "The start of an MP3 with a tag."
  @spec mp3() :: binary()
  def mp3, do: <<"ID3", 4, 0, 0, 0, 0, 0, 10, "TSSE", 0, 0, 0, 0, 0, 0>>

  @doc "The start of an M4A, as a phone's recorder writes it."
  @spec m4a() :: binary()
  def m4a, do: <<0, 0, 0, 24, "ftypM4A ", 0, 0, 2, 0, "isomiso2">>

  @doc "The start of a WAV."
  @spec wav() :: binary()
  def wav, do: <<"RIFF", 36, 0, 0, 0, "WAVEfmt ", 16, 0, 0, 0>>

  @doc "The start of an Ogg file."
  @spec ogg() :: binary()
  def ogg, do: <<"OggS", 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0>>

  @doc "The start of a WOFF2 font."
  @spec woff2() :: binary()
  def woff2, do: <<"wOF2", 0, 1, 0, 0, 0, 0, 4, 0, 0, 12, 0, 0>>

  @doc "A page with a script in it."
  @spec html() :: binary()
  def html, do: "<!doctype html><html><body><script>alert(document.domain)</script></body></html>"

  @doc "An SVG that runs a script when it is opened."
  @spec svg() :: binary()
  def svg, do: ~s|<svg xmlns="http://www.w3.org/2000/svg" onload="alert(document.domain)"/>|

  @doc "A script."
  @spec script() :: binary()
  def script, do: "alert(document.domain)"
end
