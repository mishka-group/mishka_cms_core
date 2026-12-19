# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Delivery do
  @moduledoc """
  Serves an active media object's stable URL after the host's uploads gate, before Plug.Static.
  The site and the path select a row. Only that row selects the provider and private key.
  Local files, page uploads and generated cards pass straight through.

  The folder segment is read percent-decoded, as `Plug.Static` reads it, so an encoded spelling
  of an object's address cannot let a stale local copy answer for it.

  ## Caching

  An object of an open site is sent `public, max-age=300`, so an archive or a replacement shows
  everywhere within five minutes. Any other site's is `private, no-cache`; the host's uploads gate
  then sends a closed site's files `private, no-store`. Every answer carries an ETag made from the
  version's key, which says nothing about the key. `If-None-Match` is read as a list, weak tags and
  `*` included, and answers `304` once the object is known to exist.

  Before a `304` the object is checked with the provider, since the browser would otherwise reuse
  its copy of an object that is gone. A normal `GET` of an original takes the size from the row
  and opens the stream at once.

  Each provider call is measured (`MishkaCmsCore.Runtime.Media.Provider`, "Telemetry").
  """
  @behaviour Plug

  import Plug.Conn

  alias MishkaCmsCore.Runtime.Media.{Derivatives, Provider, Storage}
  alias MishkaCmsCore.Runtime.{ShareCard, SiteAvailability}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: method, path_info: ["uploads", site, folder | rest]} = conn, _opts)
      when method in ["GET", "HEAD"] do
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
      conn |> put_type(filename) |> respond(provider, file.site_id, key, size, tag)
    else
      false -> fail(conn, :not_found)
      {:error, :not_found} when name != "original" -> fallback(conn)
      {:error, reason} -> fail(conn, reason)
    end
  end

  defp size(%{method: "GET"} = conn, provider, key, file, "original") do
    if get_req_header(conn, "if-none-match") == [],
      do: {:ok, file.size},
      else: Provider.head(provider, file.site_id, key)
  end

  defp size(_conn, provider, key, file, _name), do: Provider.head(provider, file.site_id, key)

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

  defp put_type(conn, filename) do
    headers = Map.put(ShareCard.static_headers(conn), "content-type", MIME.from_path(filename))
    merge_resp_headers(conn, headers)
  end

  defp respond(conn, provider, site_id, key, size, tag) do
    conn =
      conn
      |> put_resp_header("cache-control", cache_control(SiteAvailability.state(site_id)))
      |> put_resp_header("etag", tag)
      |> put_resp_header("accept-ranges", "bytes")

    object = {provider, site_id, key}

    cond do
      fresh?(get_req_header(conn, "if-none-match"), tag) ->
        conn |> send_resp(304, "") |> halt()

      get_req_header(conn, "if-range") not in [[], [tag]] ->
        send_part(conn, object, size, :all)

      true ->
        send_part(conn, object, size, range(get_req_header(conn, "range"), size))
    end
  end

  defp cache_control(:open), do: "public, max-age=300"
  defp cache_control(_closed), do: "private, no-cache"

  defp fresh?(headers, tag) do
    headers
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.any?(&(&1 |> String.trim() |> matches?(tag)))
  end

  defp matches?("*", _tag), do: true
  defp matches?("W/" <> weak, tag), do: weak == tag
  defp matches?(candidate, tag), do: candidate == tag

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

  defp send_part(conn, _object, size, :invalid) do
    conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "") |> halt()
  end

  defp send_part(conn, object, size, :all), do: send_bytes(conn, object, 200, size, [])

  defp send_part(conn, object, size, {first, last} = range) do
    conn
    |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
    |> send_bytes(object, 206, last - first + 1, range: range)
  end

  defp send_bytes(%{method: "HEAD"} = conn, _object, status, size, _opts) do
    conn
    |> put_resp_header("content-length", Integer.to_string(size))
    |> send_resp(status, "")
    |> halt()
  end

  defp send_bytes(conn, {provider, site_id, key}, status, _size, opts) do
    case Provider.stream(provider, site_id, key, opts) do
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
