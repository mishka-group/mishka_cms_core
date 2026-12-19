# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Providers.S3 do
  @moduledoc """
  A private bucket through AshStorage's S3 service. The host supplies `ash_storage` and
  `req_s3`; without them the provider is not offered. No blob resources, credentials in media
  records, browser upload tokens or public bucket URLs.

  ## Where a site's bucket comes from

    * **The site's own**, set on the settings page's Media tab: `media.s3.bucket`,
      `media.s3.region`, `media.s3.endpoint_url` and `media.s3.prefix`, with the keys
      `media.s3.access_key_id` and `media.s3.secret_access_key` as sealed `:secret` settings. A
      site that names a bucket uses only its own fields, never a mix with the deployment's.
    * **The deployment's**, for a site that names no bucket: the options under this module in the
      app env, with the keys read from the environment variables `MISHKA_MEDIA_ACCESS_KEY_ID` and
      `MISHKA_MEDIA_SECRET_ACCESS_KEY` (or the `:access_key_id_env` and
      `:secret_access_key_env` it names).

  Either way the options are checked by this module's `guardedstruct` (`options/1`), so a typo
  in a bucket or region is reported when it is saved or when the site is checked with `ready?/1`,
  not as a failed upload. An endpoint a site saves must be a public `https` address
  (`check_endpoint/1`).

  ## A bucket of the caller's own

  A part of the CMS with private files and per-site settings of its own passes them as
  `store:` in the options of every `MishkaCmsCore.Runtime.Media.Provider` call: a keyword or map
  of `:bucket`, `:region`, `:endpoint_url`, `:prefix`, `:access_key_id` and
  `:secret_access_key`. They go through the same struct and the same endpoint check
  (`options/2`), never mixed with the site's media bucket or the deployment's.

  `presign/3` gives a GET address of an object that works for `:expires_in` seconds (default
  `300`), with `:filename` as the download's name, `content-disposition: attachment`, so the
  bucket sends the bytes and the CMS carries none of them.

  ## Developer options

  These stay in the app env, for every site, because each distinct value starts a connection
  pool of its own:

    * `:read_pool_size`: the most reads of one endpoint open at once (default `50`). Every
      visitor reading a file holds one until the read ends, or for 60 seconds without a chunk
      taken, so a few slow clients reading large videos can fill it.
    * `:read_pool_timeout`: how long a read waits for a free connection before it answers
      `{:error, :unavailable}`, which a visitor sees as a 503 (default `5000` ms).
    * `:allowed_endpoints`: endpoints taken although they are not public `https` addresses,
      for a local or test S3 server only, such as `["http://127.0.0.1:9000"]` (default none).
      An endpoint passes when its scheme, host and port are those of one listed. Never list an
      address in production: a site admin could then point the CMS at a service of its own
      network.

  A key starts with the site's id, else the call is `{:error, :not_own_file}` and reaches no
  bucket. A failure answers `{:error, :unavailable}` (or `:not_found` for a missing object): a
  service error can carry request details, so it never reaches a form or a job.
  """
  use MishkaCmsCore.Runtime.Media.Provider,
    id: "s3",
    label: gettext_noop("S3 bucket (AWS S3 or S3-compatible)"),
    priority: 20

  use GuardedStruct

  alias AshStorage.Service.{Context, Source, UrlOptions}
  alias AshStorage.Service.S3, as: Service
  alias MishkaCmsCore.Runtime.SafeFetch

  @bucket "media.s3.bucket"
  @region "media.s3.region"
  @endpoint "media.s3.endpoint_url"
  @prefix "media.s3.prefix"
  @key_id "media.s3.access_key_id"
  @secret "media.s3.secret_access_key"

  guardedstruct do
    field(:bucket, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(string, not_empty, min_len=3, max_len=63, regex='^[a-z0-9][a-z0-9.\\-]*[a-z0-9]$')"
    )

    field(:region, String.t(),
      default: "us-east-1",
      derives: "sanitize(trim) validate(string, not_empty, max_len=64, regex='^[a-z0-9\\-]+$')"
    )

    field(:endpoint_url, String.t(), derives: "sanitize(trim) validate(string, max_len=2048)")

    field(:prefix, String.t(),
      default: "",
      derives: "sanitize(trim) validate(string, max_len=512, regex='^[A-Za-z0-9!_.*()/\\-]*$')"
    )

    field(:read_pool_size, integer(), default: 50, derives: "validate(integer, min_len=1)")
    field(:read_pool_timeout, integer(), default: 5000, derives: "validate(integer, min_len=1)")
  end

  @impl true
  def offered?, do: Code.ensure_loaded?(Service)

  @impl true
  def settings do
    [
      setting(@bucket, :string, gettext_noop("Bucket"),
        default: "",
        trim: true,
        validate: checked(:bucket),
        description:
          gettext_noop(
            "A private bucket for this site. Empty uses the bucket this installation is set up with. Changing it later leaves the files already stored in the old bucket unreadable here, so copy them over first."
          )
      ),
      setting(@region, :string, gettext_noop("Region"),
        default: "",
        trim: true,
        validate: checked(:region),
        description: gettext_noop("The bucket's region, such as us-east-1, or auto.")
      ),
      setting(@endpoint, :string, gettext_noop("Endpoint"),
        default: "",
        trim: true,
        validate: &endpoint/1,
        description:
          gettext_noop(
            "For an S3-compatible service, its https address. Empty for AWS S3, which the region decides."
          )
      ),
      setting(@prefix, :string, gettext_noop("Folder in the bucket"),
        default: "",
        trim: true,
        validate: checked(:prefix),
        description:
          gettext_noop(
            "Put the files under this folder of the bucket, such as library/. Optional."
          )
      ),
      secret(@key_id, gettext_noop("Access key ID"),
        description:
          gettext_noop(
            "A key that may only read, write, check and delete objects of this bucket. Stored sealed and never shown again."
          )
      ),
      secret(@secret, gettext_noop("Secret access key"),
        description: gettext_noop("Stored sealed and never shown again.")
      )
    ]
  end

  @impl true
  def ready?(site_id), do: match?({:ok, _options}, options(site_id))

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def put(site_id, key, path, type, opts) do
    with :ok <- site_key(site_id, key),
         {:module, source} <- Code.ensure_loaded(Source),
         {:ok, bytes} <- File.read(path),
         input = source.new(bytes, content_type: type, path: path),
         {:ok, _result} <-
           request(site_id, key, opts, fn s3, ctx -> s3.upload(key, input, ctx) end) do
      :ok
    else
      {:error, :not_own_file} = refused -> refused
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  @impl true
  def head(site_id, key, opts) do
    case request(site_id, key, opts, fn s3, ctx -> s3.head(key, ctx) end) do
      {:ok, %{byte_size: size}} when is_integer(size) -> {:ok, size}
      {:error, _reason} = error -> error
      _no_size -> {:error, :unavailable}
    end
  end

  @impl true
  def stream(site_id, key, opts) do
    range = Keyword.take(opts, [:range])
    request(site_id, key, opts, fn s3, ctx -> s3.stream(key, ctx, range) end)
  end

  @impl true
  def delete(site_id, key, opts),
    do: request(site_id, key, opts, fn s3, ctx -> s3.delete(key, ctx) end)

  @impl true
  def presign(site_id, key, opts) do
    signed = [presigned: true, expires_in: Keyword.get(opts, :expires_in, 300)]
    url = [disposition: :attachment, filename: opts[:filename]]

    request(site_id, key, opts, signed, fn s3, ctx ->
      s3.url(key, ctx, struct(UrlOptions, url))
    end)
  end

  @doc """
  The AshStorage service options of `site_id`'s bucket, checked: `{:ok, keyword}`, or
  `{:error, :not_ready}` for a site with no bucket or no keys, or options that do not pass the
  struct's checks. With `store:` in `opts` they are the caller's own bucket, whose endpoint
  passes `check_endpoint/1` too.
  """
  @spec options(String.t(), keyword()) :: {:ok, keyword()} | {:error, :not_ready}
  def options(site_id, opts \\ []) do
    with {:ok, fields, keys} <- source(site_id, opts[:store]),
         {:ok, struct} <- fields |> Map.merge(developer_options()) |> builder() do
      checked =
        struct
        |> Map.from_struct()
        |> Enum.reject(fn {_name, value} -> value in [nil, ""] end)
        |> Kernel.++(keys)

      {:ok, checked}
    else
      _missing_or_invalid -> {:error, :not_ready}
    end
  end

  @doc """
  Whether `url` may be a bucket's endpoint: `{:ok, url}` for a public `https` address
  (`MishkaCmsCore.Runtime.SafeFetch.check/2`) or one of the developer's `:allowed_endpoints`,
  else `{:error, sentence}` that says why.
  """
  @spec check_endpoint(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def check_endpoint(url) do
    case allowed?(origin(url)) do
      true -> {:ok, url}
      false -> with {:ok, _target} <- SafeFetch.check(url), do: {:ok, url}
    end
  end

  defp allowed?(nil), do: false

  defp allowed?(origin) do
    :mishka_cms_core
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:allowed_endpoints, [])
    |> Enum.any?(&(origin(&1) == origin))
  end

  defp origin(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host, port: port, userinfo: nil}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        {scheme, String.downcase(host), port}

      _other ->
        nil
    end
  end

  defp source(_site_id, store) when is_list(store) or is_map(store), do: store(Map.new(store))

  defp source(site_id, nil) do
    case Settings.get(@bucket, "", site_id) do
      bucket when is_binary(bucket) and bucket != "" -> own(site_id, bucket)
      _none -> deployment()
    end
  end

  defp own(site_id, bucket) do
    with key_id when is_binary(key_id) <- Settings.secret(@key_id, site_id),
         secret when is_binary(secret) <- Settings.secret(@secret, site_id) do
      fields = %{
        bucket: bucket,
        region: present(Settings.get(@region, "", site_id), "us-east-1"),
        endpoint_url: Settings.get(@endpoint, "", site_id),
        prefix: Settings.get(@prefix, "", site_id)
      }

      {:ok, fields, access_key_id: key_id, secret_access_key: secret}
    else
      _no_keys -> :error
    end
  end

  defp store(%{access_key_id: key_id, secret_access_key: secret} = store)
       when is_binary(key_id) and key_id != "" and is_binary(secret) and secret != "" do
    fields = Map.take(store, [:bucket, :region, :endpoint_url, :prefix])

    with :ok <- store_endpoint(fields[:endpoint_url]),
         do: {:ok, fields, access_key_id: key_id, secret_access_key: secret}
  end

  defp store(_no_keys), do: :error

  defp store_endpoint(endpoint) when endpoint in [nil, ""], do: :ok
  defp store_endpoint(endpoint), do: with({:ok, _url} <- check_endpoint(endpoint), do: :ok)

  defp deployment do
    config = Application.get_env(:mishka_cms_core, __MODULE__, [])
    key_id = System.get_env(config[:access_key_id_env] || "MISHKA_MEDIA_ACCESS_KEY_ID")
    secret = System.get_env(config[:secret_access_key_env] || "MISHKA_MEDIA_SECRET_ACCESS_KEY")

    case {config[:bucket], key_id, secret} do
      {bucket, key_id, secret}
      when is_binary(bucket) and is_binary(key_id) and is_binary(secret) ->
        fields = config |> Keyword.take([:bucket, :region, :endpoint_url, :prefix]) |> Map.new()
        {:ok, fields, access_key_id: key_id, secret_access_key: secret}

      _not_set_up ->
        :error
    end
  end

  defp developer_options do
    :mishka_cms_core
    |> Application.get_env(__MODULE__, [])
    |> Keyword.take([:read_pool_size, :read_pool_timeout])
    |> Map.new()
  end

  defp present(value, default) when value in [nil, ""], do: default
  defp present(value, _default), do: value

  defp request(site_id, key, opts, extra \\ [], fun) do
    with :ok <- site_key(site_id, key),
         {:module, s3} <- Code.ensure_loaded(Service),
         {:module, context} <- Code.ensure_loaded(Context),
         {:ok, options} <- options(site_id, opts) do
      case fun.(s3, context.new(options ++ extra)) do
        {:error, %{__struct__: AshStorage.Error.NotFound}} -> {:error, :not_found}
        {:error, _reason} -> {:error, :unavailable}
        result -> result
      end
    else
      {:error, :not_own_file} = refused -> refused
      _missing -> {:error, :unavailable}
    end
  end

  defp site_key(site_id, key) do
    case String.starts_with?(key, site_id <> "/") do
      true -> :ok
      false -> {:error, :not_own_file}
    end
  end

  defp checked(field) do
    fn
      "" ->
        {:ok, ""}

      value ->
        case builder(%{:bucket => "media", field => value}) do
          {:ok, struct} -> {:ok, Map.fetch!(struct, field)}
          {:error, _errors} -> {:error, dgettext_noop("errors", "This value is not valid here.")}
        end
    end
  end

  defp endpoint(""), do: {:ok, ""}

  # ONE SENTENCE FOR EVERY REFUSAL: an endpoint the developer listed for a local server passes
  # whatever its scheme, so "only https" would not be the whole rule.
  defp endpoint(url) do
    case check_endpoint(url) do
      {:ok, _url} = taken -> taken
      {:error, _why} -> {:error, dgettext_noop("errors", "Use a public https:// address.")}
    end
  end
end
