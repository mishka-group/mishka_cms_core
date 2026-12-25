# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCoreWeb.AssetsController do
  @moduledoc """
  High-performance asset delivery controller for CSS and JavaScript resources.

  Provides optimized asset serving with intelligent compression selection,
  aggressive caching strategies, and multi-site support. Designed for
  production-grade performance with minimal latency and maximum throughput.

  ## Key Features

  - **Multi-site Asset Management**: Site-specific asset delivery and isolation
  - **Intelligent Compression**: Automatic Brotli/Gzip selection based on client capabilities
  - **Aggressive Caching**: Long-term browser caching with immutable cache directives
  - **CSRF Protection**: Automatic CSRF bypass for JavaScript assets
  - **Graceful Fallbacks**: Custom error handling with informative fallback content
  - **Optimal Headers**: Production-optimized HTTP headers for performance

  ## Asset Types Supported

  - **CSS Assets**: Stylesheets with appropriate content-type headers
  - **JavaScript Assets**: Scripts with CSRF protection disabled

  ## Compression Strategy

  The controller implements intelligent compression selection:
  1. **Brotli**: Preferred compression for modern browsers (highest efficiency)
  2. **Gzip**: Fallback compression for broader browser support
  3. **Uncompressed**: Raw assets for clients without compression support

  ## Who gets a bundle

  A bundle is answered only at its current hash, and only to whom may see its site, read from ETS:

    * on the address of its own site: anyone while the site is up; while it is offline, its
      stylesheet to anyone, since the offline page its visitors get links it, and its script to its
      admins and the masters;
    * on any other address: a master, as the page builder's canvas asks for it, and whoever holds
      a preview link of that site (`?preview=<token>`), by the same rule as its own address;
    * the content editor's stylesheet for a site (`MishkaCmsCore.Runtime.ContentEditorStyles`): a
      master, and an admin of that site;
    * `__shared_base__`, the global bundle, built from the global rows and hooks alone: anyone.

  A lazy JS hook's module (`MishkaCmsCore.Runtime.Compilers.JavaScriptCompiler.lazy_type/1`) is
  answered at `/assets/js/<site>/<hash>.js` too, by its own hash, to whom may see that site's script,
  with the same headers — and only while the site's current bundle loads it.

  A script is also answered at `/assets/js/<site>/current.js`, for a page drawn before its site had one:
  see `js/2`.

  Anything else — a stale or unknown hash, another site's bundle, a site that is down — is a 404
  that no cache keeps. A plugin on `web:request:asset_unavailable` hears it first, with
  `%{site: site_name, type: "css" | "js", reason: reason}` as its meta, and may answer instead by
  halting the conn.

  ## Caching Strategy

  The URL carries the bundle's hash, so a bundle never changes at a given URL, and no answer sends
  the session cookie:
  - **Site up**: `public, max-age=31536000, immutable`
  - **Site down, to its admins or a master, or its stylesheet while it is offline**:
    `private, max-age=31536000, immutable`

  ## Usage Examples

  ### CSS Asset Delivery
  ```
  GET /assets/css/mysite
  Accept-Encoding: br, gzip, deflate

  Response:
  Content-Type: text/css
  Content-Encoding: br
  Cache-Control: public, max-age=31536000, immutable
  ```

  ### JavaScript Asset Delivery
  ```
  GET /assets/js/mysite
  Accept-Encoding: gzip, deflate

  Response:
  Content-Type: text/javascript
  Content-Encoding: gzip
  Cache-Control: public, max-age=31536000, immutable
  ```

  ## Route Integration

  Registered via `MishkaCmsCoreWeb.Routes` under the `:public` extension route type:

      def routes(:public) do
        [
          {:get, "/assets/css/:site/:hash", MishkaCmsCoreWeb.AssetsController, :css},
          {:get, "/assets/js/:site/:hash", MishkaCmsCoreWeb.AssetsController, :js}
        ]
      end

  ## Asset Storage Integration

  Integrates with `MishkaCmsCore.Runtime.States.AssetsState` for:
  - Site-specific asset retrieval
  - Compressed asset variants (brotli_css, gzip_css, brotli_js, gzip_js)
  - Raw asset fallbacks
  - High-performance ETS-based lookups

  ## Error Handling

  A missing bundle, or a hash that is not the current one, is a 404 with `cache-control: no-store`.
  A missing compressed variant falls back to the uncompressed bundle.

  ## Performance Optimizations

  - **Zero Database Queries**: Direct ETS state access
  - **Minimal Processing**: Streamlined request handling
  - **Header Optimization**: Production-tuned response headers
  - **Compression Selection**: Client-optimized encoding selection

  ## Security Considerations

  - **CSRF Protection**: Automatically disabled for JavaScript assets
  - **Site Isolation**: Assets scoped to requesting site
  - **Content-Type Validation**: Proper MIME types for asset security
  - **Cache Security**: Immutable caching prevents cache poisoning

  ## CDN Integration

  Optimized for CDN deployment:
  - Long-term caching headers for edge caching
  - Immutable directive for aggressive caching
  - Optional CORS headers for cross-domain assets (commented)

  ## Production Considerations

  - Monitor asset hit rates and cache performance
  - Implement asset versioning for cache invalidation
  - Consider CDN integration for global distribution
  - Monitor compression ratios and client capabilities
  - Implement asset preloading strategies
  - Consider HTTP/2 server push for critical assets

  ## Multi-site Architecture

  Assets are isolated per site:
  - Site parameter determines asset scope
  - Independent asset compilation per site
  - Site-specific fallback messages
  - Tenant-isolated asset storage

  ## Extension Points

  The controller includes commented extension points for:
  - CORS header configuration for external assets
  - Additional asset types (fonts, images, etc.)
  - Custom compression algorithms
  - Asset fingerprinting and versioning
  """
  use Phoenix.Controller, formats: [:html, :json]
  import Plug.Conn
  alias MishkaCmsCore.Accounts.Helper
  alias MishkaCmsCore.Runtime.{ContentEditorStyles, DraftPreviewAssets, SiteAvailability}
  alias MishkaCmsCore.Runtime.Compilers.{Helpers, JavaScriptCompiler, Shared}
  alias MishkaCmsCore.Runtime.States.{AssetsState, SiteState}
  alias MishkaInstaller.Event.Hook

  @shared_base "__shared_base__"
  @public "public, max-age=31536000, immutable"
  @private "private, max-age=31536000, immutable"

  # A page's own script tag, put in once more: the address answers when the script is built.
  @ask_again """
  (() => {
    const again = document.createElement("script");
    again.src = document.currentScript.src;
    document.head.append(again);
  })();
  """

  plug :keep_session_unwritten

  def css(conn, params), do: serve(conn, params, "css")

  @doc """
  A site's script at its hash. `current.js` is the address of a page drawn before the site had one: right
  after a first start, or in a new container. The page has nothing else that runs, so the request
  itself waits: it is held until the script is built, and then sent on to its hash. The script starts the
  page's socket, which brings the stylesheet.

  It is held for `config :mishka_cms_core, :bundle_wait` milliseconds, 25 seconds unless set, less than
  a proxy waits for an answer. Then it is answered with a script that asks again, so a build that takes
  minutes is waited for too. A site whose script failed to build is answered 404 at once.
  """
  def js(conn, %{"site" => site, "hash" => "current.js"}) do
    with {:ok, _cache_control} <- audience(conn, site, "js"),
         {:ok, answer} <- current_script(site) do
      conn |> put_private(:plug_skip_csrf_protection, true) |> current(answer)
    else
      {:error, reason} -> refuse(conn, site, "js", reason)
    end
  end

  def js(conn, params),
    do: put_private(conn, :plug_skip_csrf_protection, true) |> serve(params, "js")

  defp current(conn, :building) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_content_type("text/javascript")
    |> send_resp(200, @ask_again)
  end

  # In the folder it was asked from, so a lazy hook's module is found beside it.
  defp current(conn, href) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn |> put_resp_header("cache-control", "no-store") |> redirect(to: href <> query)
  end

  defp current_script(site) do
    cond do
      href = Shared.site_js_href(site) -> {:ok, href}
      Helpers.asset_build_failure(site, "js") -> {:error, :missing}
      true -> {:ok, site |> build_heard() |> Task.await(:infinity)}
    end
  end

  # In a process of its own, so the connection's hears none of the messages.
  defp build_heard(site) do
    until = System.monotonic_time(:millisecond) + bundle_wait()

    Task.async(fn ->
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "site:#{site}:assets")
      heard(site, until)
    end)
  end

  # Asked after the subscription, so a build that ended in between is seen, and again at each message,
  # which may be of another node's build.
  defp heard(site, until) do
    case Shared.site_js_href(site) do
      nil ->
        :telemetry.execute([:mishka_cms, :assets, :waiting], %{count: 1}, %{site: site})

        receive do
          {:js_updated, _hash} -> heard(site, until)
        after
          max(until - System.monotonic_time(:millisecond), 0) -> :building
        end

      href ->
        href
    end
  end

  defp bundle_wait, do: Application.get_env(:mishka_cms_core, :bundle_wait, 25_000)

  # The viewer is read off the session, which a bundle never changes, so no answer sends the cookie.
  defp keep_session_unwritten(conn, _opts), do: configure_session(conn, ignore: true)

  defp serve(conn, %{"site" => site, "hash" => hash}, type) do
    with {:ok, asset} <- stored(site, type, Path.rootname(hash)),
         {:ok, cache_control} <- audience(conn, site, type) do
      send_bundle(conn, site, type, asset, cache_control)
    else
      {:error, reason} -> refuse(conn, site, type, reason)
    end
  end

  # The bundle at its current hash — or, for a script, a lazy hook's module that bundle loads.
  defp stored(site, type, hash) do
    Enum.find_value(assets(type, hash), {:error, :missing}, fn asset ->
      case AssetsState.get!(site, asset) do
        %{hash: ^hash, value: value} when is_binary(value) and value != "" -> {:ok, asset}
        _missing_or_stale -> nil
      end
    end)
  end

  defp assets("js", hash), do: ["js", JavaScriptCompiler.lazy_type(hash)]
  defp assets(type, _hash), do: [type]

  defp audience(_conn, @shared_base, _type), do: {:ok, @public}

  defp audience(conn, site, type) do
    viewer = conn.assigns[:current_user]

    cond do
      match?(%{name: ^site}, conn.assigns[:current_site]) ->
        by_state(cached_site_id(site), viewer, type)

      Helper.master_admin?(viewer, :dashboard) ->
        {:ok, @private}

      editor_admin?(site, viewer) ->
        {:ok, @private}

      true ->
        preview(conn.params["preview"], cached_site_id(site), viewer, type)
    end
  end

  # The content editor's stylesheet for a site (`ContentEditorStyles`), to an admin of that site.
  defp editor_admin?(id, viewer) do
    case ContentEditorStyles.site_of(id) do
      {:ok, site_id} -> Helper.site_admin?(viewer, site_id, :dashboard)
      :error -> false
    end
  end

  # A preview link of this site, by the same rule as its own address.
  defp preview(token, site_id, viewer, type) when is_binary(site_id) do
    case DraftPreviewAssets.site(token) do
      {:ok, ^site_id} ->
        with {:ok, _cache} <- by_state(site_id, viewer, type), do: {:ok, @private}

      _another_site_or_none ->
        {:error, :address}
    end
  end

  defp preview(_token, _not_cached, _viewer, _type), do: {:error, :address}

  defp by_state(site_id, viewer, type) do
    case SiteAvailability.state(site_id) do
      :open ->
        {:ok, @public}

      # The offline page an offline site shows its visitors links this stylesheet.
      :offline when type == "css" ->
        {:ok, @private}

      state ->
        if SiteAvailability.allowed_in?(state, site_id, viewer),
          do: {:ok, @private},
          else: {:error, state}
    end
  end

  defp cached_site_id(site) do
    case SiteState.get_by_name(site) do
      {:ok, %{id: site_id}} -> site_id
      _not_cached -> nil
    end
  end

  defp refuse(conn, site, type, reason) do
    conn =
      Hook.call("web:request:asset_unavailable", conn,
        meta: %{site: site, type: type, reason: reason}
      )

    if conn.halted,
      do: conn,
      else: conn |> put_resp_header("cache-control", "no-store") |> send_resp(404, "") |> halt()
  end

  defp send_bundle(conn, site, type, asset, cache_control) do
    :telemetry.span(
      [:mishka_cms, :assets, :serve],
      %{site: site, asset_type: type},
      fn ->
        conn =
          %{conn: conn, site: site, type: type}
          |> then(&Hook.call("AssetsController.Serve.BeforeServe", &1))
          |> Map.get(:conn)

        {encoding, key} = encoding_and_key(conn, asset)

        %{content: content, encoding: encoding} =
          %{site: site, key: key, type: type, asset: asset, encoding: encoding}
          |> then(&Hook.call("AssetsController.Serve.BeforeAssetLookup", &1))
          |> lookup_asset()
          |> then(&Hook.call("AssetsController.Serve.AfterAssetLookup", &1))

        result =
          %{
            conn: conn,
            content: content,
            encoding: encoding,
            type: type,
            headers: %{
              "content-type" => if(type == "css", do: "text/css", else: "text/javascript"),
              "cache-control" => cache_control
            }
          }
          |> then(&Hook.call("AssetsController.Serve.BeforeResponse", &1))
          |> respond(site, type)

        {result, %{}}
      end
    )
  end

  defp encoding_and_key(conn, asset) do
    accepted = conn |> get_req_header("accept-encoding") |> List.first("") |> String.downcase()

    cond do
      accepted =~ "br" -> {"br", "brotli_#{asset}"}
      accepted =~ "gzip" -> {"gzip", "gzip_#{asset}"}
      true -> {nil, asset}
    end
  end

  defp lookup_asset(data) do
    {get_asset, encoding} =
      case AssetsState.get_value(data.site, data.key) do
        nil -> {AssetsState.get_value(data.site, data.asset), nil}
        found -> {found, data.encoding}
      end

    :telemetry.execute(
      [:mishka_cms, :assets, if(get_asset, do: :cache_hit, else: :cache_miss)],
      %{count: 1, size: if(get_asset, do: byte_size(get_asset), else: 0)},
      %{site: data.site, asset_type: data.type, key: data.key}
    )

    %{content: get_asset, encoding: encoding}
  end

  defp respond(%{content: nil} = data, site, type), do: refuse(data.conn, site, type, :missing)

  # The body is a compiled asset with its own stored content type, never request input.
  # sobelow_skip ["XSS.SendResp"]
  defp respond(data, _site, _type) do
    data.conn
    |> put_resp_header("content-type", data.headers["content-type"])
    |> put_encoding(data.encoding)
    |> put_resp_header("cache-control", data.headers["cache-control"])
    # If you have external assets, you can add them here or BeforeResponse events plugins
    # |> then(
    #   &if(type == "css", do: put_resp_header(&1, "access-control-allow-origin", "*"), else: &1)
    # )
    |> send_resp(200, data.content)
  end

  defp put_encoding(conn, nil), do: conn
  defp put_encoding(conn, encoding), do: put_resp_header(conn, "content-encoding", encoding)
end
