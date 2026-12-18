# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.Providers.S3 do
  @moduledoc """
  A private bucket through AshStorage's S3 service. The host supplies `ash_storage` and
  `req_s3` and configures the service options under this module at runtime. No blob
  resources, credentials in media records, browser upload tokens or public bucket URLs.
  """
  use MishkaCmsCore.ProviderRegistry, event: "media:providers", priority: 20

  alias AshStorage.Service.{Context, Source}
  alias AshStorage.Service.S3, as: Service

  @behaviour MishkaCmsCore.Runtime.Media.Provider

  @impl true
  def id, do: "s3"

  def offered? do
    opts = options()
    is_binary(opts[:bucket]) and opts[:bucket] != "" and Code.ensure_loaded?(Service)
  end

  @impl true
  # Only a staged upload or the renderer's private output, never a path from a URL.
  # sobelow_skip ["Traversal.FileModule"]
  def put(key, path, type) do
    with {:module, source} <- Code.ensure_loaded(Source),
         {:ok, bytes} <- File.read(path),
         input = source.new(bytes, content_type: type, path: path),
         {:ok, _result} <- request(fn s3, ctx -> s3.upload(key, input, ctx) end) do
      :ok
    else
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  @impl true
  def head(key) do
    case request(fn s3, ctx -> s3.head(key, ctx) end) do
      {:ok, %{byte_size: size}} when is_integer(size) -> {:ok, size}
      {:error, _reason} = error -> error
      _no_size -> {:error, :unavailable}
    end
  end

  @impl true
  def stream(key, opts), do: request(fn s3, ctx -> s3.stream(key, ctx, opts) end)

  @impl true
  def delete(key), do: request(fn s3, ctx -> s3.delete(key, ctx) end)

  # The host can compile AshStorage after Core. Resolve the optional modules at runtime
  # and keep service errors, which can carry request details, out of forms and jobs.
  defp request(fun) do
    with {:module, s3} <- Code.ensure_loaded(Service),
         {:module, context} <- Code.ensure_loaded(Context) do
      case fun.(s3, context.new(options())) do
        {:error, %{__struct__: AshStorage.Error.NotFound}} -> {:error, :not_found}
        {:error, _reason} -> {:error, :unavailable}
        result -> result
      end
    else
      _missing -> {:error, :unavailable}
    end
  end

  defp options do
    Application.get_env(:mishka_cms_core, __MODULE__, [])
    |> Keyword.put_new(:access_key_id_env, "MISHKA_MEDIA_ACCESS_KEY_ID")
    |> Keyword.put_new(:secret_access_key_env, "MISHKA_MEDIA_SECRET_ACCESS_KEY")
  end
end
