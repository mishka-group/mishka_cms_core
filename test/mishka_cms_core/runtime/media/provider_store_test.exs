# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.ProviderStoreTest do
  @moduledoc "A caller's own store passed to the built-in providers, and the S3 endpoint check."
  use ExUnit.Case, async: false

  alias MishkaCmsCore.Runtime.Media.Provider
  alias MishkaCmsCore.Runtime.Media.Providers.{Local, S3}

  @storage [:mishka_cms, :media, :storage, :stop]

  describe "the local provider with a folder of the caller's own" do
    setup do
      root = Path.join(System.tmp_dir!(), "media_store_#{System.unique_integer([:positive])}")
      source = Path.join(root <> "_source", "report.pdf")
      File.mkdir_p!(Path.dirname(source))
      File.write!(source, "0123456789")
      on_exit(fn -> Enum.each([root, root <> "_source"], &File.rm_rf/1) end)
      site_id = Ash.UUID.generate()
      %{root: root, source: source, site_id: site_id, opts: [store: [root: root]]}
    end

    test "stores, reads, ranges, names and deletes a file under the folder", ctx do
      %{site_id: site_id, opts: opts} = ctx
      key = "#{site_id}/product/v1/report.pdf"

      assert :ok = Provider.put(Local, site_id, key, ctx.source, "application/pdf", opts)
      assert {:ok, path} = Local.path(site_id, key, opts)
      assert path == Path.join(Path.expand(ctx.root), key)
      assert File.read!(path) == "0123456789"
      assert {:ok, 10} = Provider.head(Local, site_id, key, opts)
      assert {:ok, chunks} = Provider.stream(Local, site_id, key, [range: {2, 4}] ++ opts)
      assert Enum.join(chunks) == "234"
      assert [_one] = ctx.root |> Path.join("#{site_id}/product/v1/*") |> Path.wildcard()

      assert :ok = Provider.delete(Local, site_id, key, opts)
      assert :ok = Provider.delete(Local, site_id, key, opts)
      assert {:error, :not_found} = Local.path(site_id, key, opts)
      assert {:error, :not_found} = Provider.head(Local, site_id, key, opts)
    end

    test "an overwrite replaces the bytes and a failed copy leaves no part file", ctx do
      %{site_id: site_id, opts: opts} = ctx
      key = "#{site_id}/report.pdf"
      assert :ok = Provider.put(Local, site_id, key, ctx.source, "application/pdf", opts)
      File.write!(ctx.source, "new")
      assert :ok = Provider.put(Local, site_id, key, ctx.source, "application/pdf", opts)
      assert {:ok, 3} = Provider.head(Local, site_id, key, opts)

      missing = Path.join(ctx.root, "missing.pdf")
      assert {:error, :enoent} = Provider.put(Local, site_id, key, missing, "x", opts)
      assert ["report.pdf"] == File.ls!(Path.join(ctx.root, site_id))
    end

    test "a key of another site, one that climbs out or has odd characters is refused", ctx do
      %{site_id: site_id, opts: opts} = ctx

      for key <- [
            "#{Ash.UUID.generate()}/report.pdf",
            "#{site_id}",
            "#{site_id}/",
            "#{site_id}/../escape",
            "#{site_id}/./report.pdf",
            "/#{site_id}/report.pdf",
            "#{site_id}/re port.pdf",
            "#{site_id}/report.pdf\n",
            "../#{site_id}/report.pdf"
          ] do
        assert {:error, :not_own_file} =
                 Provider.put(Local, site_id, key, ctx.source, "x", opts),
               key

        assert {:error, :not_own_file} = Local.path(site_id, key, opts), key
        assert {:error, :not_own_file} = Provider.delete(Local, site_id, key, opts), key
      end

      assert {:error, :not_own_file} =
               Provider.put(Local, site_id, "#{site_id}/a.pdf", ctx.source, "x", store: [])

      refute File.exists?(Path.join(Path.dirname(ctx.root), "escape"))
    end

    test "a media key is still confined to the site's media folder without a store", ctx do
      key = "#{ctx.site_id}/report.pdf"
      assert {:error, :not_own_file} = Provider.put(Local, ctx.site_id, key, ctx.source, "x")
    end

    test "it signs no address, measured as any other call", ctx do
      :telemetry_test.attach_event_handlers(self(), [@storage])
      key = "#{ctx.site_id}/report.pdf"
      assert {:error, :unsupported} = Provider.presign(Local, ctx.site_id, key, ctx.opts)
      refute_received {@storage, _ref, _measures, %{operation: :presign}}
    end
  end

  describe "the S3 provider with a bucket of the caller's own" do
    setup do
      previous = Application.fetch_env(:mishka_cms_core, S3)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:mishka_cms_core, S3, value)
          :error -> Application.delete_env(:mishka_cms_core, S3)
        end
      end)

      Application.put_env(:mishka_cms_core, S3, bucket: "deployment-bucket", read_pool_size: 7)

      store = %{
        bucket: "private-files",
        region: "eu-west-1",
        prefix: "files/",
        access_key_id: "AKIA-OWN",
        secret_access_key: "own-secret"
      }

      %{site_id: Ash.UUID.generate(), store: store}
    end

    test "its options are the caller's own, checked, with the developer's read limits", ctx do
      assert {:ok, options} = S3.options(ctx.site_id, store: ctx.store)
      assert options[:bucket] == "private-files"
      assert options[:region] == "eu-west-1"
      assert options[:prefix] == "files/"
      assert {options[:access_key_id], options[:secret_access_key]} == {"AKIA-OWN", "own-secret"}
      assert options[:read_pool_size] == 7
      assert {:ok, ^options} = S3.options(ctx.site_id, store: Map.to_list(ctx.store))
    end

    test "a store without both keys, with a bad bucket or a private endpoint is not ready", ctx do
      for store <- [
            Map.delete(ctx.store, :secret_access_key),
            Map.put(ctx.store, :access_key_id, ""),
            Map.put(ctx.store, :bucket, "UPPER"),
            Map.delete(ctx.store, :bucket),
            Map.put(ctx.store, :endpoint_url, "http://127.0.0.1:9000"),
            Map.put(ctx.store, :endpoint_url, "https://10.0.0.8")
          ] do
        assert {:error, :not_ready} = S3.options(ctx.site_id, store: store), inspect(store)
      end
    end

    test "a key of another site is refused before any bucket is asked", ctx do
      other = "#{Ash.UUID.generate()}/file.pdf"

      for call <- [
            &Provider.head(S3, ctx.site_id, other, store: &1),
            &Provider.delete(S3, ctx.site_id, other, store: &1),
            &Provider.stream(S3, ctx.site_id, other, store: &1),
            &Provider.presign(S3, ctx.site_id, other, store: &1, expires_in: 60),
            &Provider.put(S3, ctx.site_id, other, "/missing", "x", store: &1)
          ] do
        assert {:error, :not_own_file} = call.(ctx.store)
      end
    end

    test "a listed test endpoint passes on its scheme, host and port only", ctx do
      put_allowed(["http://127.0.0.1:9000", "HTTP://MinIO.Local:9100/"])
      store = Map.put(ctx.store, :endpoint_url, "http://127.0.0.1:9000")
      assert {:ok, options} = S3.options(ctx.site_id, store: store)
      assert options[:endpoint_url] == "http://127.0.0.1:9000"

      for url <- [
            "http://127.0.0.1:9000",
            "http://127.0.0.1:9000/",
            "http://minio.local:9100",
            "http://minio.local:9100/path"
          ] do
        assert {:ok, ^url} = S3.check_endpoint(url)
      end

      for url <- [
            "http://127.0.0.1:9001",
            "https://127.0.0.1:9000",
            "http://127.0.0.1",
            "http://localhost:9000",
            "http://user:pass@127.0.0.1:9000",
            "ftp://127.0.0.1:9000",
            "not a url"
          ] do
        assert {:error, sentence} = S3.check_endpoint(url), url
        assert sentence =~ ~r/\w/
      end
    end

    test "the Media tab's endpoint takes a listed test endpoint and still refuses others" do
      endpoint = Enum.find(S3.settings(), &(&1.key == "media.s3.endpoint_url"))
      assert {:error, _sentence} = endpoint.validate.("http://127.0.0.1:9000")
      put_allowed(["http://127.0.0.1:9000"])
      assert {:ok, "http://127.0.0.1:9000"} = endpoint.validate.("http://127.0.0.1:9000")
      assert {:error, _sentence} = endpoint.validate.("http://127.0.0.1:9001")
    end
  end

  defp put_allowed(endpoints) do
    config = Application.get_env(:mishka_cms_core, S3, [])
    Application.put_env(:mishka_cms_core, S3, Keyword.put(config, :allowed_endpoints, endpoints))
  end
end
