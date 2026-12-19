# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.S3Test do
  @moduledoc """
  Opt-in integration test against an existing private test bucket. Each run owns a fresh prefix.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Providers.S3
  alias MishkaCmsCore.Test.Files

  if !System.get_env("MISHKA_TEST_S3_BUCKET") do
    @moduletag skip: "Set MISHKA_TEST_S3_BUCKET to run the private bucket integration test"
  end

  setup do
    opts = [
      bucket: System.fetch_env!("MISHKA_TEST_S3_BUCKET"),
      region: System.fetch_env!("MISHKA_TEST_S3_REGION"),
      endpoint_url: System.fetch_env!("MISHKA_TEST_S3_ENDPOINT"),
      access_key_id_env: "MISHKA_TEST_S3_ACCESS_KEY_ID",
      secret_access_key_env: "MISHKA_TEST_S3_SECRET_ACCESS_KEY",
      prefix: "test/#{Ash.UUID.generate()}/"
    ]

    for {name, value} <- [{:media_provider, "s3"}, {S3, opts}] do
      previous = Application.fetch_env(:mishka_cms_core, name)
      Application.put_env(:mishka_cms_core, name, value)

      on_exit(fn ->
        case previous do
          {:ok, previous} -> Application.put_env(:mishka_cms_core, name, previous)
          :error -> Application.delete_env(:mishka_cms_core, name)
        end
      end)
    end

    assert {:ok, S3} = Media.Provider.fetch("s3")
    site = create_site!()
    admin = create_user_with_permissions!(["*"], site_id: site.id)
    %{opts: [actor: admin, tenant: site.id]}
  end

  test "a real object and its variants are served only through active media", %{opts: opts} do
    original = Files.png("s3")
    media = upload!("bird.png", original, opts)
    assert media.storage_provider == "s3"
    key = Media.Storage.key(media)
    assert {:ok, size} = S3.head(media.site_id, key, [])
    assert size == byte_size(original)
    assert %{status: 200, resp_body: ^original} = get(media.relative_path)

    partial =
      Plug.Test.conn(:get, media.relative_path) |> Plug.Conn.put_req_header("range", "bytes=1-4")

    assert %{status: 206, resp_body: bytes} = Media.Delivery.call(partial, [])
    assert bytes == binary_part(original, 1, 4)

    assert {:ok, [:tiny, :thumb, :small, :medium, :large, :og]} =
             Media.Derivatives.make(media.site_id, media.relative_path)

    thumb = Media.Derivatives.url(media.relative_path, :thumb)
    assert %{status: 200, resp_body: "RIFF" <> _} = get(thumb)

    {:ok, archived} = Ash.destroy(media, [return_destroyed?: true] ++ opts)
    assert get(thumb).status == 404
    assert get(media.relative_path).status == 404

    archived |> Ash.Changeset.for_destroy(:permanent_destroy, %{}, opts) |> Ash.destroy!()
    assert %{failure: 0} = Oban.drain_queue(queue: :media)
    assert {:error, :not_found} = S3.head(media.site_id, key, [])

    assert {:error, :not_found} =
             S3.head(media.site_id, Media.Storage.key(media, "thumb.webp"), [])
  end

  test "large byte ranges work across chunks and a replacement has its own ETag", %{opts: opts} do
    bytes = Files.mp4() <> :crypto.strong_rand_bytes(256 * 1024)
    media = upload!("clip.mp4", bytes, opts)
    path = media.relative_path
    assert %{status: 200, resp_body: ^bytes} = original = get(path)
    assert [tag] = Plug.Conn.get_resp_header(original, "etag")

    part = Plug.Test.conn(:get, path) |> Plug.Conn.put_req_header("range", "bytes=23-200000")
    assert %{status: 206, resp_body: range} = Media.Delivery.call(part, [])
    assert range == binary_part(bytes, 23, 200_000 - 23 + 1)

    staged = Path.join(System.tmp_dir!(), "gervaz_#{Ash.UUID.generate()}_clip.mp4")
    File.write!(staged, Files.mp4())
    on_exit(fn -> File.rm(staged) end)
    updated = Ash.update!(media, %{media_files: [%{path: staged, client_name: "clip.mp4"}]}, opts)
    cleanup(updated)
    assert updated.relative_path == path
    stale = Plug.Test.conn(:get, path) |> Plug.Conn.put_req_header("if-none-match", tag)
    assert %{status: 200, resp_body: current} = Media.Delivery.call(stale, [])
    assert current == Files.mp4()
    assert %{failure: 0} = Oban.drain_queue(queue: :media)
    assert {:error, :not_found} = S3.head(media.site_id, Media.Storage.key(media), [])
  end

  test "credentials are required and an error does not expose the object or fall back to disk", %{
    opts: opts
  } do
    media = upload!("offline.png", Files.png("private"), opts)
    config = Application.fetch_env!(:mishka_cms_core, S3)
    missing = "MISSING_TEST_KEY_#{Ash.UUID.generate()}"

    Application.put_env(
      :mishka_cms_core,
      S3,
      Keyword.put(config, :secret_access_key_env, missing)
    )

    try do
      assert {:error, :unavailable} = S3.head(media.site_id, Media.Storage.key(media), [])
      assert %{status: 503, resp_body: "", halted: true} = response = get(media.relative_path)
      assert Plug.Conn.get_resp_header(response, "cache-control") == ["no-store"]
    after
      Application.put_env(:mishka_cms_core, S3, config)
    end
  end

  defp upload!(filename, bytes, opts) do
    path = Plug.Upload.random_file!("s3")
    File.write!(path, bytes)
    attrs = %{file: Ash.Type.File.from_path(path), original_filename: filename}
    media = Media |> Ash.ActionInput.for_action(:upload, attrs, opts) |> Ash.run_action!()
    cleanup(media)
    media
  end

  defp cleanup(media) do
    on_exit(fn ->
      for name <- [
            "original" | Enum.map(Media.Derivatives.variants(), &Media.Derivatives.filename/1)
          ] do
        S3.delete(media.site_id, Media.Storage.key(media, name), [])
      end
    end)
  end

  defp get(path), do: Media.Delivery.call(Plug.Test.conn(:get, path), [])
end
