# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Delivery do
  @moduledoc """
  Serves an active media object's stable URL after the host's uploads gate, before Plug.Static.
  The site and the path select a row. Only that row selects the provider and private key.
  Local files, page uploads and generated cards pass straight through.
  """
  @behaviour Plug

  import Plug.Conn

  alias MishkaCmsCore.Runtime.Media.{Derivatives, Storage}
  alias MishkaCmsCore.Runtime.ShareCard

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: method, path_info: ["uploads", site, folder | rest]} = conn, _opts)
      when method in ["GET", "HEAD"] do
    # Plug.Static decodes each segment. An encoded spelling of an object must not
    # let a stale local copy answer when the canonical address is unavailable.
    case {URI.decode(folder), rest} do
      {"media", _} ->
        serve(conn, site, rest, "original")

      {"variants", [_, _ | _]} ->
        {name, inner} = List.pop_at(rest, -1)
        serve(conn, site, inner, name)

      _other ->
        conn
    end
  end

  def call(conn, _opts), do: conn

  defp serve(conn, site, inner, name) do
    path = "/uploads/" <> Enum.join([site, "media" | inner], "/")

    case Storage.find(site, path) do
      :local -> conn
      {:ok, provider, file} -> deliver(conn, provider, file, name)
      {:error, reason} -> fail(conn, reason)
    end
  end

  defp deliver(conn, provider, file, name) do
    key = Storage.key(file, name)

    with true <- allowed?(conn, name),
         {:ok, size} <- size(conn, provider, key, file, name) do
      tag = ~s("#{Base.url_encode64(:crypto.hash(:sha256, key), padding: false)}")
      filename = if name == "original", do: file.relative_path, else: name
      conn |> put_type(filename) |> respond(provider, key, size, tag)
    else
      false -> fail(conn, :not_found)
      {:error, :not_found} when name != "original" -> fallback(conn)
      {:error, reason} -> fail(conn, reason)
    end
  end

  # A normal GET opens the stream. Before a 304 we must check the object
  # still exists, since the browser would otherwise reuse its cached bytes.
  defp size(%{method: "GET"} = conn, provider, key, file, "original") do
    if get_req_header(conn, "if-none-match") == [], do: {:ok, file.size}, else: provider.head(key)
  end

  defp size(_conn, provider, key, _file, _name), do: provider.head(key)

  defp allowed?(%{path_info: ["uploads", _, "media" | _]}, "original"), do: true

  defp allowed?(%{path_info: ["uploads", _, "variants" | _]}, name),
    do: Enum.any?(Derivatives.variants(), &(Derivatives.filename(&1) == name))

  defp allowed?(_noncanonical, _name), do: false

  defp fallback(conn) do
    case Derivatives.call(conn, []) do
      %{halted: true} = redirect -> redirect
      _invalid -> fail(conn, :not_found)
    end
  end

  # Only an inspected library path or a configured variant name reaches this point.
  # The same nosniff and SVG sandbox headers apply as for the host's local files.
  defp put_type(conn, filename) do
    headers = Map.put(ShareCard.static_headers(conn), "content-type", MIME.from_path(filename))
    merge_resp_headers(conn, headers)
  end

  defp respond(conn, provider, key, size, tag) do
    conn =
      conn
      |> put_resp_header("cache-control", "private, no-cache")
      |> put_resp_header("etag", tag)
      |> put_resp_header("accept-ranges", "bytes")

    cond do
      tag in get_req_header(conn, "if-none-match") ->
        conn |> send_resp(304, "") |> halt()

      get_req_header(conn, "if-range") not in [[], [tag]] ->
        send_part(conn, provider, key, size, :all)

      true ->
        send_part(conn, provider, key, size, range(get_req_header(conn, "range"), size))
    end
  end

  defp range(["bytes=-0"], _size), do: :invalid
  defp range(["bytes=" <> _], 0), do: :invalid

  defp range(["bytes=" <> spec], size) when byte_size(spec) <= 41 do
    case Integer.parse(spec) do
      {n, ""} when n < 0 ->
        {max(0, size + n), size - 1}

      {first, "-" <> _} when first >= size ->
        :invalid

      {first, "-"} when first >= 0 ->
        {first, size - 1}

      {first, "-" <> rest} when first >= 0 ->
        case Integer.parse(rest) do
          {last, ""} when last >= first -> {first, min(last, size - 1)}
          _invalid -> :all
        end

      _other ->
        :all
    end
  end

  defp range(_other, _size), do: :all

  defp send_part(conn, _provider, _key, size, :invalid) do
    conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "") |> halt()
  end

  defp send_part(conn, provider, key, size, :all),
    do: send_bytes(conn, provider, key, 200, size, [])

  defp send_part(conn, provider, key, size, {first, last} = range) do
    conn
    |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
    |> send_bytes(provider, key, 206, last - first + 1, range: range)
  end

  defp send_bytes(%{method: "HEAD"} = conn, _provider, _key, status, size, _opts) do
    conn
    |> put_resp_header("content-length", Integer.to_string(size))
    |> send_resp(status, "")
    |> halt()
  end

  defp send_bytes(conn, provider, key, status, _size, opts) do
    case provider.stream(key, opts) do
      {:ok, chunks} ->
        Enum.reduce_while(chunks, send_chunked(conn, status), &send_chunk/2) |> halt()

      {:error, reason} ->
        fail(conn, reason)
    end
  end

  defp send_chunk(bytes, conn) do
    case chunk(conn, bytes) do
      {:ok, sent} -> {:cont, sent}
      {:error, _closed} -> {:halt, conn}
    end
  end

  defp fail(conn, reason) do
    status = if reason == :not_found, do: 404, else: 503
    conn |> put_resp_header("cache-control", "no-store") |> send_resp(status, "") |> halt()
  end
end
