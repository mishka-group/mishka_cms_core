# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.S3SitesTest.S3Settings do
  @moduledoc "The S3 provider's settings, registered for the sites of this test."
  def definitions, do: MishkaCmsCore.Runtime.Media.Providers.S3.settings()
end

defmodule MishkaCmsCore.Runtime.Media.S3SitesTest do
  @moduledoc """
  Opt-in integration test: two sites, each with a bucket of its own on one S3 server that the
  test lists in `:allowed_endpoints`, such as a local MinIO. Each run owns a fresh prefix.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Provider
  alias MishkaCmsCore.Runtime.Media.Providers.S3
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Files

  if !(System.get_env("MISHKA_TEST_S3_BUCKET_A") && System.get_env("MISHKA_TEST_S3_BUCKET_B")) do
    @moduletag skip:
                 "Set MISHKA_TEST_S3_BUCKET_A and MISHKA_TEST_S3_BUCKET_B to run the two-site bucket test"
  end

  setup do
    snapshot = SettingsState.snapshot()
    providers = Application.get_env(:mishka_cms_core, :settings_providers, [])
    previous = Application.fetch_env(:mishka_cms_core, S3)
    endpoint = System.fetch_env!("MISHKA_TEST_S3_ENDPOINT")

    on_exit(fn ->
      SettingsState.restore(snapshot)
      Application.put_env(:mishka_cms_core, :settings_providers, providers)

      case previous do
        {:ok, value} -> Application.put_env(:mishka_cms_core, S3, value)
        :error -> Application.delete_env(:mishka_cms_core, S3)
      end
    end)

    Application.put_env(
      :mishka_cms_core,
      :settings_providers,
      providers ++ [__MODULE__.S3Settings]
    )

    Settings.load_definitions()
    Application.put_env(:mishka_cms_core, S3, allowed_endpoints: [endpoint])

    %{
      a: site!(System.fetch_env!("MISHKA_TEST_S3_BUCKET_A"), endpoint),
      b: site!(System.fetch_env!("MISHKA_TEST_S3_BUCKET_B"), endpoint),
      endpoint: endpoint
    }
  end

  test "each site's upload lands in its own bucket and never answers for the other site", %{
    a: a,
    b: b
  } do
    put_bucket!(a)
    put_bucket!(b)
    from_a = upload!(a, "a.png", Files.png("site a"))
    from_b = upload!(b, "b.png", Files.png("site b"))
    assert {from_a.storage_provider, from_b.storage_provider} == {"s3", "s3"}
    key_a = Media.Storage.key(from_a)
    key_b = Media.Storage.key(from_b)

    assert {:ok, _size} = Provider.head(S3, a.id, key_a, store: a.store)
    assert {:error, :not_found} = Provider.head(S3, a.id, key_a, store: b.store)
    assert {:ok, _size} = Provider.head(S3, b.id, key_b, store: b.store)
    assert {:error, :not_found} = Provider.head(S3, b.id, key_b, store: a.store)

    assert {:error, :not_own_file} = Provider.head(S3, b.id, key_a)
    assert {:error, :not_own_file} = Provider.delete(S3, b.id, key_a)
    assert {:error, :not_own_file} = Provider.presign(S3, b.id, key_a, expires_in: 60)
    assert {:ok, _size} = Provider.head(S3, a.id, key_a)

    bytes_a = Files.png("site a")
    assert %{status: 200, resp_body: ^bytes_a} = get(from_a.relative_path)
    assert %{status: 404} = get(String.replace(from_a.relative_path, a.id, b.id))
    assert %{status: 404} = get(String.replace(from_b.relative_path, b.id, a.id))
  end

  test "a site moved from disk to S3 keeps serving its disk files and stores new ones in S3",
       %{a: a} do
    old = upload!(a, "old.png", Files.png("on disk"))
    assert old.storage_provider == "local"
    on_exit(fn -> Media.delete_file_from_storage(old.relative_path, a.id) end)

    put_bucket!(a)
    new = upload!(a, "new.png", Files.png("in s3"))
    assert new.storage_provider == "s3"
    assert {:ok, _size} = Provider.head(S3, a.id, Media.Storage.key(new), store: a.store)

    passed = get(old.relative_path)
    refute passed.halted
    assert {:ok, %{active: path}} = Media.storage_paths(old.relative_path, a.id)
    assert File.read!(path) == Files.png("on disk")

    bytes = Files.png("in s3")
    assert %{status: 200, resp_body: ^bytes} = get(new.relative_path)
  end

  test "a presigned link reads the object from its own bucket for its lifetime", %{a: a} do
    put_bucket!(a)
    media = upload!(a, "linked.png", Files.png("linked"))
    key = Media.Storage.key(media)

    assert {:ok, url} =
             Provider.presign(S3, a.id, key, store: a.store, expires_in: 60, filename: "Bird.png")

    assert %{status: 200, body: body, headers: headers} = Req.get!(url, retry: false)
    assert body == Files.png("linked")
    assert ["attachment; filename=\"Bird.png\""] = headers["content-disposition"]

    assert {:ok, other} = Provider.presign(S3, a.id, key, store: b_store(a), expires_in: 60)
    assert %{status: 404} = Req.get!(other, retry: false)

    tampered = String.replace(url, "X-Amz-Expires=60", "X-Amz-Expires=600")
    assert %{status: 403} = Req.get!(tampered, retry: false)
  end

  defp site!(bucket, endpoint) do
    site = create_site!()
    admin = create_user_with_permissions!(["*"], site_id: site.id)

    store = %{
      bucket: bucket,
      region: System.fetch_env!("MISHKA_TEST_S3_REGION"),
      endpoint_url: endpoint,
      prefix: "test/#{Ash.UUID.generate()}/",
      access_key_id: System.fetch_env!("MISHKA_TEST_S3_ACCESS_KEY_ID"),
      secret_access_key: System.fetch_env!("MISHKA_TEST_S3_SECRET_ACCESS_KEY")
    }

    %{id: site.id, opts: [actor: admin, tenant: site.id], store: store}
  end

  # The bucket as a site admin saves it on the Media tab: the endpoint passes the field's check.
  defp put_bucket!(site) do
    endpoint = Settings.definition("media.s3.endpoint_url")
    assert {:ok, url} = Settings.cast(endpoint, site.store.endpoint_url)

    for {key, value} <- [
          {"media.s3.bucket", site.store.bucket},
          {"media.s3.region", site.store.region},
          {"media.s3.endpoint_url", url},
          {"media.s3.prefix", site.store.prefix},
          {"media.s3.access_key_id", site.store.access_key_id},
          {"media.s3.secret_access_key", site.store.secret_access_key},
          {Provider.setting_key(), "s3"}
        ] do
      {:ok, _} = Settings.put(key, value, site_id: site.id)
    end

    assert {:ok, S3} = Provider.for_site(site.id)
  end

  defp b_store(site), do: %{site.store | bucket: System.fetch_env!("MISHKA_TEST_S3_BUCKET_B")}

  defp upload!(site, filename, bytes) do
    path = Plug.Upload.random_file!("s3")
    File.write!(path, bytes)
    attrs = %{file: Ash.Type.File.from_path(path), original_filename: filename}
    media = Media |> Ash.ActionInput.for_action(:upload, attrs, site.opts) |> Ash.run_action!()
    cleanup(site, media)
    media
  end

  defp cleanup(site, media) do
    on_exit(fn ->
      for name <- [
            "original" | Enum.map(Media.Derivatives.variants(), &Media.Derivatives.filename/1)
          ] do
        Provider.delete(S3, site.id, Media.Storage.key(media, name), store: site.store)
      end
    end)
  end

  defp get(path), do: Media.Delivery.call(Plug.Test.conn(:get, path), [])
end
