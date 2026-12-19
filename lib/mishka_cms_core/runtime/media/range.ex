# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Range do
  @moduledoc """
  Reads a request's `Range` header for an object of a known size, as
  `MishkaCmsCore.Runtime.Media.Delivery` serves it, so any route that sends stored bytes answers
  ranges the same way.

      Range.parse(Plug.Conn.get_req_header(conn, "range"), size)

  It answers:

    * `{first, last}`, both ends included, for one satisfiable range: `bytes=START-END` (the end
      cut to the object's last byte), `bytes=START-` and `bytes=-SUFFIX`. Send a `206` with
      `content-range: bytes first-last/size`, and pass it to
      `MishkaCmsCore.Runtime.Media.Provider.stream/4` as `range:`.
    * `:invalid` for a range that starts past the end, a suffix of nothing, or any range of an
      empty object. Send a `416` with `content-range: bytes */size`.
    * `:all` for no header, several headers or ranges, or one that is not a byte range. HTTP
      lets a server answer those with the whole object, a `200`.
  """

  @typedoc "What a `Range` header asks for."
  @type t :: {non_neg_integer(), non_neg_integer()} | :all | :invalid

  @doc "The range `headers` (the values of `range`) ask for, of an object of `size` bytes."
  @spec parse([String.t()], non_neg_integer()) :: t()
  def parse(["bytes=" <> spec], size) when byte_size(spec) <= 41,
    do: spec |> String.trim() |> bytes(size)

  def parse(_none_or_several, _size), do: :all

  defp bytes("-0", _size), do: :invalid
  defp bytes(_spec, 0), do: :invalid

  defp bytes(spec, size) do
    case Integer.parse(spec) do
      {n, ""} when n < 0 -> {max(0, size + n), size - 1}
      {first, "-" <> _rest} when first >= size -> :invalid
      {first, "-"} when first >= 0 -> {first, size - 1}
      {first, "-" <> rest} when first >= 0 -> until(first, Integer.parse(rest), size)
      _other -> :all
    end
  end

  defp until(first, {last, ""}, size) when last >= first, do: {first, min(last, size - 1)}
  defp until(_first, _invalid, _size), do: :all
end
