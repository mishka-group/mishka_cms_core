# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Derivatives do
  @moduledoc """
  Pictures at the size they are shown: a fixed set of named variants of each media picture, made
  once by `MishkaCmsCore.Runtime.Workers.MediaDerivativesWorker` in a peer BEAM
  (`MishkaCmsCore.Isolated`, libvips never runs in the server) and served as plain files by the
  host's uploads `Plug.Static`. A public request never decodes anything: it is a file, a redirect
  to the original, or a 404.

  This module is the only place that knows the variant names and the address grammar. Every other
  part, here and in the extensions, asks `url/3` or `attributes/2` and never builds an address.

  ## Variants

  The set, each value a developer option:

      config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Derivatives,
        variants: [
          tiny: [width: 96, height: 96, fit: :cover, format: :webp, quality: 75],
          thumb: [width: 320, height: 320, fit: :cover, format: :webp, quality: 78],
          small: [width: 480, format: :webp, quality: 80],
          medium: [width: 960, format: :webp, quality: 80],
          large: [width: 1920, format: :webp, quality: 80],
          og: [width: 1200, height: 630, fit: :cover, enlarge: true, format: :jpg, quality: 82]
        ]

  `fit: :cover` crops to the box from the centre; without it a variant is `width` wide at the
  picture's own shape. Only `enlarge: true` makes a variant bigger than its source, so `og` is
  always exactly its box and the others are never wider than the picture. Every variant is turned
  as the EXIF orientation says, moved into sRGB and written without metadata. An animated picture
  gets its `fit: :cover` variants from its first frame and no others, so `small`, `medium` and
  `large` answer with the original, which keeps the animation; `attributes/2`, and `url/3` given
  the row, name the original itself for one (its row's `dimensions` count its `frames`), so neither
  a page nor the admin ever asks for those.

  ## Addresses and files

  The address and the file under the static folder are the same string:

      /uploads/<site_id>/variants/<folder>/<file name>/<variant>.<webp|jpg>

  A tree of its own beside `media/`, so the media folder rules and the archive move are unchanged.
  The variants of a picture are removed in the same call that replaces, archives or deletes its
  file (`MishkaCmsCore.Runtime.Media`), and a job is queued when a picture is stored, replaced or
  restored.

  ## The fallback

  The host mounts this module as a plug right after its uploads `Plug.Static`, so it only sees a
  request that found no file: a variant address of a media picture whose job has not run yet, or
  failed, answers `302` to the original with `cache-control: no-store`. Anything else passes
  through untouched, and a redirect never leaves the host.

  ## Another delivery

  A CDN or an image service can write the addresses instead:

      config :mishka_cms_core, MishkaCmsCore.Runtime.Media.Derivatives, delivery: MySite.ImageCdn

  The module implements `c:url/3`. The files are made either way, so addresses already saved in
  pages keep working.

  The other options: `:timeout`, the most milliseconds the peer may take for one picture (default
  `60_000`), and `:renderer`, the `{module, function}` the peer runs (default
  `{MishkaCmsCore.Runtime.Media.Inspect, :variants}`), which a test swaps for one that kills the
  peer.
  """

  @behaviour Plug

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.{Inspect, Provider, Storage}
  alias MishkaCmsCore.Runtime.Workers.MediaDerivativesWorker

  require Ash.Query

  @doc "Writes the address of the media picture `path` at `variant`, for a `delivery:` module."
  @callback url(path :: String.t(), {variant :: atom(), spec :: keyword()}, opts :: keyword()) ::
              String.t()

  @default_variants [
    tiny: [width: 96, height: 96, fit: :cover, format: :webp, quality: 75],
    thumb: [width: 320, height: 320, fit: :cover, format: :webp, quality: 78],
    small: [width: 480, format: :webp, quality: 80],
    medium: [width: 960, format: :webp, quality: 80],
    large: [width: 1920, format: :webp, quality: 80],
    og: [width: 1200, height: 630, fit: :cover, enlarge: true, format: :jpg, quality: 82]
  ]

  @picture_extensions ~w(.jpg .jpeg .png .gif .webp .avif)

  @srcset [:small, :medium, :large]

  @event [:mishka_cms, :media, :derivatives]

  @doc """
  The variants, `[{name, spec}]`: the `:variants` option of this module's config, or the set in
  the moduledoc.
  """
  @spec variants() :: [{atom(), keyword()}]
  def variants, do: config(:variants, @default_variants)

  @doc "The spec of the variant `name`, or `:error` for a name that is not one."
  @spec spec(atom()) :: {:ok, keyword()} | :error
  def spec(name), do: Keyword.fetch(variants(), name)

  @doc """
  The address of the media picture `path` at the named `variant`.

  `path` is a stored `relative_path` (`/uploads/<site_id>/media/<folder>/<file>`), with no query.
  Anything that is not a media picture of a site comes back unchanged: an external address, an
  SVG, a document, a video, a path with a query, an unknown variant. `nil` gives `nil`. Never
  raises; reads no disk and no database.

  `opts`: `v:` (an integer, a string or a `DateTime`) adds `?v=` for a place that shows a picture
  that may just have been replaced.

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg", :thumb)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/variants/news/a.jpg/thumb.webp"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg", :og)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/variants/news/a.jpg/og.jpg"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.png", :tiny, v: 1700000000)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/variants/news/a.png/tiny.webp?v=1700000000"

      iex> url("https://example.com/a.jpg", :thumb)
      "https://example.com/a.jpg"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/logo.svg", :thumb)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/logo.svg"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/docs/a.pdf", :thumb)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/docs/a.pdf"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg?v=1", :thumb)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg?v=1"

      iex> url("/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg", :poster)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.jpg"

      iex> url("/uploads/not-a-site/media/news/a.jpg", :thumb)
      "/uploads/not-a-site/media/news/a.jpg"

      iex> url(nil, :thumb)
      nil

  Given a Media row, or a map with `relative_path` and `dimensions`, it answers the address the
  row is drawn from at `variant`. That is the variant's address, except for an animation
  (`frames` above 1 in its dimensions) at a variant without `fit: :cover`, which is never made
  for one: it answers the original, with its `v:`, so the browser never follows a `302` and the
  animation plays.

      iex> url(%{relative_path: "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.gif", dimensions: %{width: 200, height: 100, frames: 3}}, :large, v: 1)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.gif?v=1"

      iex> url(%{relative_path: "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.gif", dimensions: %{width: 200, height: 100, frames: 3}}, :thumb)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/variants/news/a.gif/thumb.webp"

      iex> url(%{relative_path: "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/media/news/a.gif", dimensions: %{width: 200, height: 100}}, :large)
      "/uploads/0b5fd6c0-1c55-4b8e-9a43-0d3e1f6a8c11/variants/news/a.gif/large.webp"
  """
  @spec url(String.t() | map() | nil, atom(), keyword()) :: String.t() | nil
  def url(path_or_media, variant, opts \\ [])

  def url(path, variant, opts) when is_binary(path) and is_atom(variant) do
    with {:ok, spec} <- spec(variant),
         {:ok, site_id, inner} <- media_picture(path) do
      address(config(:delivery, nil), path, {variant, spec}, {site_id, inner}, opts)
    else
      _not_a_media_picture -> path
    end
  end

  def url(%{} = media, variant, opts) when is_atom(variant) do
    path = field(media, :relative_path)

    with true <- animated?(field(media, :dimensions)),
         {:ok, spec} <- spec(variant),
         {:ok, _site_id, _inner} <- media_picture(path) do
      drawn(path, variant, Keyword.get(spec, :fit), opts)
    else
      _made_or_not_a_media_picture -> url(path, variant, opts)
    end
  end

  def url(path, _variant, _opts), do: path

  defp drawn(path, variant, :cover, opts), do: url(path, variant, opts)
  defp drawn(path, _variant, _not_cropped, opts), do: versioned(path, opts[:v])

  defp address(nil, _path, {variant, spec}, {site_id, inner}, opts) do
    "/uploads/#{site_id}/variants/#{Enum.join(inner, "/")}/#{variant}.#{extension(spec)}"
    |> versioned(opts[:v])
  end

  defp address(delivery, path, variant, _place, opts), do: delivery.url(path, variant, opts)

  defp versioned(address, nil), do: address
  defp versioned(address, %DateTime{} = at), do: versioned(address, DateTime.to_unix(at))
  defp versioned(address, v), do: address <> "?v=" <> URI.encode_www_form(to_string(v))

  @doc """
  The attributes an `<img>` for the media row `media` carries: `src` (the `medium` variant),
  `srcset` from `small`, `medium` and `large` with their true widths (`min(variant, source)` from
  the row's dimensions, equal ones dropped), `sizes`, `width` and `height`. A row with no
  dimensions gets `src` only; an animation (`frames` above 1 in its dimensions) gets its original
  as `src`, with `width` and `height`, since those three variants are never made for it; a row
  that is not a media picture of a site (an SVG, an external address) gets its own address as
  `src` and nothing else.

  `media` is a Media row or a map with `relative_path` and `dimensions`. `opts`: `sizes:` (default
  `"100vw"`), `tag:` (`"img"`, the default, or `"source"`, which has no `src`).
  """
  @spec attributes(map(), keyword()) :: %{optional(String.t()) => String.t() | pos_integer()}
  def attributes(media, opts \\ []) do
    path = field(media, :relative_path)

    media
    |> img(path, url(path, :medium), opts)
    |> for_tag(Keyword.get(opts, :tag, "img"))
  end

  defp img(_media, path, path, _opts), do: %{"src" => path}

  defp img(media, path, src, opts) do
    dimensions = field(media, :dimensions)

    case {size(dimensions), animated?(dimensions)} do
      {{width, height}, true} ->
        %{"src" => path, "width" => width, "height" => height}

      {{width, height}, false} ->
        %{
          "src" => src,
          "srcset" => srcset(path, width),
          "sizes" => Keyword.get(opts, :sizes, "100vw"),
          "width" => width,
          "height" => height
        }

      {nil, _animated?} ->
        %{"src" => src}
    end
  end

  defp animated?(dimensions) do
    case field(dimensions, :frames) do
      frames when is_integer(frames) and frames > 1 -> true
      _still -> false
    end
  end

  defp srcset(path, source_width) do
    @srcset
    |> Enum.flat_map(fn name ->
      case spec(name) do
        {:ok, spec} -> [{url(path, name), min(spec[:width], source_width)}]
        :error -> []
      end
    end)
    |> Enum.uniq_by(fn {_address, width} -> width end)
    |> Enum.map_join(", ", fn {address, width} -> "#{address} #{width}w" end)
  end

  defp for_tag(attributes, "source"), do: Map.delete(attributes, "src")
  defp for_tag(attributes, _img), do: attributes

  defp size(%{} = dimensions) do
    case {field(dimensions, :width), field(dimensions, :height)} do
      {width, height}
      when is_integer(width) and is_integer(height) and width > 0 and height > 0 ->
        {width, height}

      _unmeasured ->
        nil
    end
  end

  defp size(_none), do: nil

  defp field(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, to_string(key))
  defp field(_none, _key), do: nil

  @doc """
  Queues the variants of the media picture `relative_path` of the site `site_id` to be made; `:ok`
  without a job for anything that is not a media picture of that site. Inside a transaction the
  job is part of it.
  """
  @spec enqueue(String.t(), String.t()) :: :ok | {:error, term()}
  def enqueue(site_id, relative_path) do
    case media_picture(relative_path) do
      {:ok, ^site_id, _inner} -> insert(%{site_id: site_id, path: relative_path})
      _not_a_picture -> :ok
    end
  end

  defp insert(args) do
    case Oban.insert(MediaDerivativesWorker.new(args)) do
      {:ok, _job} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Queues a job for each live picture row of the site `site_id`. A job skips each variant whose file
  is there, so a second run writes nothing.
  """
  @spec backfill(String.t()) :: :ok
  def backfill(site_id) do
    Media
    |> Ash.Query.filter(type == :images)
    |> Ash.Query.select([:relative_path])
    |> Ash.stream!(tenant: site_id, authorize?: false)
    |> Stream.filter(&match?({:ok, ^site_id, _inner}, media_picture(&1.relative_path)))
    |> Stream.map(&MediaDerivativesWorker.new(%{site_id: site_id, path: &1.relative_path}))
    |> Stream.chunk_every(500)
    |> Enum.each(&Oban.insert_all/1)
  end

  @doc """
  Makes the variants of the media picture `relative_path` of the site `site_id` whose files are not
  there yet, in a peer BEAM, each written beside its final name and renamed, so a half-written one
  is never served. The work of `MishkaCmsCore.Runtime.Workers.MediaDerivativesWorker`.

  `{:ok, made}` with the names made (`[]` when all were there), `{:cancel, reason}` for a picture
  that will never give any (no source file, unreadable, over the pixel limit), `{:error, reason}`
  when the peer died, which a retry may get past.

  Emits `[:mishka_cms, :media, :derivatives, :start | :stop]`; `:stop` measures `:duration` and
  `:bytes` (written) and its metadata has `:site_id`, `:path`, `:made` and `:outcome` (`:ok`,
  `:cancel` or `:error`).
  """
  @spec make(String.t(), String.t()) :: {:ok, [atom()]} | {:cancel, term()} | {:error, term()}
  def make(site_id, relative_path) do
    meta = %{site_id: site_id, path: relative_path}

    :telemetry.span(@event, meta, fn ->
      {result, bytes} = made(site_id, relative_path)

      made =
        case result do
          {:ok, names} -> names
          _failed -> []
        end

      {result, %{bytes: bytes}, Map.merge(meta, %{made: made, outcome: elem(result, 0)})}
    end)
  end

  defp made(site_id, relative_path) do
    case Storage.find(site_id, relative_path) do
      :local -> local(site_id, relative_path)
      {:ok, provider, file} -> remote(provider, file)
      {:error, :not_found} -> {{:cancel, :no_source}, 0}
      {:error, reason} -> {{:error, reason}, 0}
    end
  end

  # The temporary directory is named after a fresh Plug.Upload, independent of the URL.
  # sobelow_skip ["Traversal.FileModule"]
  defp remote(provider, file) do
    with {:ok, _site, _inner} <- media_picture(file.relative_path),
         [_ | _] = missing <- missing_objects(provider, file),
         {:ok, source} <- Storage.download(provider, file) do
      dir = source <> ".variants"

      try do
        case render(source, dir, missing) do
          {{:ok, names}, _bytes} = made ->
            result = publish(provider, file, dir, Keyword.take(missing, names))

            with :ok <- Storage.check_version(file), :ok <- result do
              made
            else
              {:error, reason} -> {{:error, reason}, 0}
            end

          failed ->
            failed
        end
      after
        Plug.Upload.delete(source)
        File.rm_rf(dir)
      end
    else
      [] -> {{:ok, []}, 0}
      :error -> {{:cancel, :no_source}, 0}
      {:error, reason} -> {{:error, reason}, 0}
    end
  end

  # Only a missing key needs writing. A provider outage is a job error, never a cache miss.
  defp missing_objects(provider, file) do
    Enum.reduce_while(variants(), [], fn variant, missing ->
      case Provider.head(provider, file.site_id, Storage.key(file, filename(variant))) do
        {:ok, _size} -> {:cont, missing}
        {:error, :not_found} -> {:cont, missing ++ [variant]}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp publish(provider, media, dir, variants) do
    Enum.reduce_while(variants, :ok, fn variant, :ok ->
      key = Storage.key(media, filename(variant))

      case Provider.put(provider, media.site_id, key, file(dir, variant), MIME.from_path(key)) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp local(site_id, relative_path) do
    with {:ok, source, dir} <- source(site_id, relative_path),
         [_ | _] = missing <- missing(dir) do
      render(source, dir, missing)
    else
      [] -> {{:ok, []}, 0}
      {:cancel, reason} -> {{:cancel, reason}, 0}
    end
  end

  defp source(site_id, relative_path) do
    with {:ok, %{active: active}} <- Media.storage_paths(relative_path, site_id),
         {:ok, ^site_id, _inner} <- media_picture(relative_path),
         true <- File.regular?(active),
         {:ok, dir} <- dir(site_id, relative_path) do
      {:ok, active, dir}
    else
      _no_source -> {:cancel, :no_source}
    end
  end

  defp missing(dir), do: Enum.reject(variants(), &File.regular?(file(dir, &1)))

  defp render(source, dir, missing) do
    args = [source, dir, missing, [max_pixels: Media.max_pixels()]]
    opts = [nice: 10, timeout: config(:timeout, 60_000), env: [{~c"VIPS_CONCURRENCY", ~c"1"}]]

    {module, function} = config(:renderer, {Inspect, :variants})

    case MishkaCmsCore.Isolated.run(module, function, args, opts) do
      {:ok, {:ok, files}} -> {{:ok, Enum.map(files, & &1.name)}, Enum.sum_by(files, & &1.bytes)}
      {:ok, {:error, reason}} -> {{:cancel, reason}, 0}
      {:error, reason} -> {{:error, reason}, 0}
    end
  end

  @doc """
  Removes every variant of the media picture `relative_path` of the site `site_id`, and each folder
  of the variants tree it leaves empty. `:ok` when there were none.
  """
  @spec remove(String.t(), String.t()) :: :ok
  def remove(site_id, relative_path) do
    with {:ok, dir} <- dir(site_id, relative_path) do
      File.rm_rf(dir)
      cleanup(Path.dirname(dir), root(site_id))
    end

    :ok
  end

  defp cleanup(dir, root) do
    if String.starts_with?(dir, root <> "/") and File.ls(dir) == {:ok, []} do
      File.rmdir(dir)
      cleanup(Path.dirname(dir), root)
    end
  end

  @doc """
  The folder the variants of the media picture `relative_path` of the site `site_id` are written to,
  or `:error` for a path that is not a media picture of that site.
  """
  @spec dir(String.t(), String.t()) :: {:ok, Path.t()} | :error
  def dir(site_id, relative_path) do
    with {:ok, ^site_id, inner} <- media_picture(relative_path),
         {:ok, clean} <- Path.safe_relative(Path.join(inner), root(site_id)) do
      {:ok, Path.join(root(site_id), clean)}
    else
      _not_one -> :error
    end
  end

  defp root(site_id), do: Path.join([Media.static_dir(), "uploads", site_id, "variants"])

  @doc false
  @spec file(Path.t(), {atom(), keyword()}) :: Path.t()
  def file(dir, variant), do: Path.join(dir, filename(variant))

  @doc false
  def filename({name, spec}), do: "#{name}.#{extension(spec)}"

  defp extension(spec), do: spec |> Keyword.get(:format, :webp) |> to_string()

  # A media picture of a site: `/uploads/<uuid>/media/<segments>` with no query, no empty, `.` or
  # `..` segment, and a picture's extension on the last. Answers the site and the segments under
  # `media/`, read from the string alone.
  defp media_picture("/uploads/" <> rest) do
    with [site_id, "media" | [_ | _] = inner] <- String.split(rest, "/"),
         {:ok, ^site_id} <- Ecto.UUID.cast(site_id),
         true <- Enum.all?(inner, &segment?/1),
         true <- picture?(List.last(inner)) do
      {:ok, site_id, inner}
    else
      _not_one -> :error
    end
  end

  defp media_picture(_path), do: :error

  defp segment?(segment) do
    segment not in ["", ".", ".."] and
      not String.contains?(segment, ["?", "#", "%", "\\", <<0>>, "/"])
  end

  defp picture?(name), do: String.downcase(Path.extname(name)) in @picture_extensions

  defp config(key, default) do
    :mishka_cms_core |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(
        %Plug.Conn{
          method: method,
          path_info: ["uploads", site_id, "variants" | [_, _ | _] = rest]
        } = conn,
        _opts
      )
      when method in ["GET", "HEAD"] do
    {inner, [name]} = Enum.split(rest, -1)

    with true <- plain?(conn),
         {:ok, _spec} <- variant_file(name),
         original = "/uploads/" <> Enum.join([site_id, "media" | inner], "/"),
         {:ok, ^site_id, _inner} <- media_picture(original) do
      conn
      |> Plug.Conn.put_resp_header("location", encoded(original))
      |> Plug.Conn.put_resp_header("cache-control", "no-store")
      |> Plug.Conn.send_resp(302, "")
      |> Plug.Conn.halt()
    else
      _not_a_variant -> conn
    end
  end

  def call(conn, _opts), do: conn

  # The address as sent is the one its segments spell: no empty segment, nothing percent-encoded.
  defp plain?(%Plug.Conn{request_path: request_path, path_info: path_info}),
    do: request_path == "/" <> Enum.join(path_info, "/")

  defp variant_file(name) do
    Enum.find_value(variants(), :error, fn {variant, spec} ->
      if name == "#{variant}.#{extension(spec)}", do: {:ok, spec}
    end)
  end

  defp encoded(path) do
    path
    |> String.split("/")
    |> Enum.map_join("/", &URI.encode(&1, fn char -> URI.char_unreserved?(char) end))
  end
end
