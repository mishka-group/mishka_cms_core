# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.ProviderTest do
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.{Media, Redirect, Redirects, ShareCard, SiteIcon}
  alias MishkaCmsCore.Runtime.States.{RedirectsState, SettingsState, SiteState}
  alias MishkaCmsCore.Runtime.Workers.MediaPurgeWorker
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Files
  alias MishkaCmsCore.Test.Plugins.MediaStore

  setup do
    previous = Application.fetch_env(:mishka_cms_core, :media_provider)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:mishka_cms_core, :media_provider, value)
        :error -> Application.delete_env(:mishka_cms_core, :media_provider)
      end
    end)

    site = create_site!()
    %{site: site, admin: create_user_with_permissions!(["*"], site_id: site.id)}
  end

  test "a configured provider that is missing refuses the upload and leaves no row", ctx do
    Application.put_env(:mishka_cms_core, :media_provider, "absent")
    assert {:error, _reason} = upload(ctx, "cloud.png")
    assert [] == Ash.read!(Media, tenant: ctx.site.id, authorize?: false)
  end

  test "local remains the default and handles inspected files and byte ranges", %{site: site} do
    assert {:ok, Media.Providers.Local} = Media.Provider.fetch(Media.Provider.default())
    key = "#{site.id}/media/local-#{Ash.UUID.generate()}.png"
    file = file("local.png")
    local = Media.Providers.Local
    on_exit(fn -> local.delete(key) end)
    assert :ok = local.put(key, file.path, "image/png")
    assert {:ok, size} = local.head(key)
    assert size == byte_size(Files.png("local.png"))
    assert {:ok, chunks} = local.stream(key, range: {1, 3})
    assert Enum.join(chunks) == binary_part(Files.png("local.png"), 1, 3)
    assert :ok = local.delete(key)
    assert :ok = local.delete(key)
    assert {:error, :not_found} = local.head(key)
    assert {:error, _} = local.put("#{site.id}/media/../../../outside", file.path, "image/png")
  end

  describe "a private store registered by Mishka Installer" do
    setup do
      MediaStore.start!()
      Application.put_env(:mishka_cms_core, :media_provider, MediaStore.id())
      on_exit(&MediaStore.stop/0)
      :ok
    end

    test "stores the file once and records its provider and key, even if the default changes",
         ctx do
      assert {:ok, media} = upload(ctx, "cloud.png")
      Application.put_env(:mishka_cms_core, :media_provider, "local")
      row = Ash.get!(Media, media.id, tenant: ctx.site.id, actor: ctx.admin)
      assert row.storage_provider == "memory"
      assert [key] = MediaStore.keys()
      assert key == "#{ctx.site.id}/media/#{row.storage_key}/original"
      assert {:ok, [bytes]} = MediaStore.stream(key, [])
      assert bytes == Files.png("cloud.png")
      refute File.exists?(Path.join(Media.static_dir(), row.relative_path))
    end

    test "the database refuses a duplicate name and its extra object is removed", ctx do
      assert {:ok, _media} = upload(ctx, "copy.png")
      assert [original] = MediaStore.keys()
      assert {:error, _reason} = upload(ctx, "copy.png")
      assert [^original] = MediaStore.keys()
    end

    test "replacement changes the version, retains its URL and deletes only the previous object",
         ctx do
      {:ok, media} = upload(ctx, "first.png")
      [first] = MediaStore.keys()
      Application.put_env(:mishka_cms_core, :media_provider, "local")

      updated =
        media
        |> Ash.Changeset.for_update(:update, %{media_files: [file("second.png")]},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.update!()

      assert updated.relative_path == media.relative_path
      assert updated.storage_provider == media.storage_provider
      refute updated.storage_key == media.storage_key
      refute File.exists?(Path.join(Media.static_dir(), media.relative_path))
      assert first in MediaStore.keys()
      Oban.drain_queue(queue: :media)
      refute first in MediaStore.keys()
      assert {:ok, [bytes]} = MediaStore.stream(Media.Storage.key(updated), [])
      assert bytes == Files.png("second.png")
    end

    test "a rejected replacement leaves the original and no unclaimed object", ctx do
      {:ok, media} = upload(ctx, "first.png")
      {:ok, _other} = upload(ctx, "taken.png")
      original = Enum.sort(MediaStore.keys())

      assert {:error, _error} =
               media
               |> Ash.Changeset.for_update(
                 :update,
                 %{name: "taken", media_files: [file("second.png")]},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()

      assert Enum.sort(MediaStore.keys()) == original

      assert Ash.get!(Media, media.id, tenant: ctx.site.id, actor: ctx.admin).storage_key ==
               media.storage_key
    end

    test "archive and restore keep the object private, permanent deletion removes it", ctx do
      {:ok, media} = upload(ctx, "picture.png")
      [key] = MediaStore.keys()
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, archived} = Ash.destroy(media, [return_destroyed?: true] ++ opts)
      assert [^key] = MediaStore.keys()
      restored = archived |> Ash.Changeset.for_update(:unarchive, %{}, opts) |> Ash.update!()
      assert restored.storage_key == media.storage_key
      assert [^key] = MediaStore.keys()
      restored |> Ash.Changeset.for_destroy(:permanent_destroy, %{}, opts) |> Ash.destroy!()
      Oban.drain_queue(queue: :media)
      assert [] == MediaStore.keys()
    end

    test "the original and the resized pictures keep their URLs and disappear on archive", ctx do
      {:ok, media} = upload(ctx, "image.png")
      path = media.relative_path
      thumb = Media.Derivatives.url(path, :thumb)

      assert %{status: 200, resp_body: original} = request(:get, path)
      assert original == Files.png("image.png")
      assert %{status: 302} = redirect = request(:get, thumb)
      assert Plug.Conn.get_resp_header(redirect, "location") == [path]
      assert {:ok, made} = Media.Derivatives.make(ctx.site.id, path)
      assert :thumb in made
      assert {:ok, []} = Media.Derivatives.make(ctx.site.id, path)
      assert %{status: 200, resp_body: "RIFF" <> _} = request(:get, thumb)
      refute File.exists?(Path.join(Media.static_dir(), thumb))
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, archived} = Ash.destroy(media, [return_destroyed?: true] ++ opts)
      assert %{status: 404} = request(:get, thumb)
      assert %{status: 404} = request(:get, path)

      assert "data:image/webp;base64," <> _ =
               Ash.load!(archived, :archived_data_url, opts).archived_data_url

      archived |> Ash.Changeset.for_update(:unarchive, %{}, opts) |> Ash.update!()
      assert %{status: 200, resp_body: ^original} = request(:get, path)
      assert %{status: 200} = request(:get, thumb)
    end

    test "HEAD, byte ranges, conditional reads and site boundaries", ctx do
      {:ok, media} = upload(ctx, "range.png")
      path = media.relative_path
      assert %{status: 200, resp_body: ""} = head = request(:head, path)
      assert Plug.Conn.get_resp_header(head, "content-length") == [to_string(media.size)]
      assert [tag] = Plug.Conn.get_resp_header(head, "etag")
      assert %{status: 304} = request(:get, path, [{"if-none-match", tag}])
      assert %{status: 206, resp_body: part} = request(:get, path, [{"range", "bytes=1-4"}])
      assert part == binary_part(Files.png("range.png"), 1, 4)
      assert %{status: 416} = request(:get, path, [{"range", "bytes=9999-"}])
      assert %{status: 404} = request(:get, String.replace(path, ctx.site.id, create_site!().id))
      assert %{status: 404} = request(:get, String.replace(path, "uncategorized", "../media"))

      for other <- [
            String.replace(path, "obj-", "%6fbj-"),
            String.replace(path, "media", "%6dedia")
          ] do
        assert %{status: 404, halted: true} = request(:get, other)
      end

      MediaStore.stop()
      assert %{status: 503} = request(:get, path)
    end

    test "a stale edit cannot replace or purge the version that won", ctx do
      {:ok, media} = upload(ctx, "source.png")
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      updated = Ash.update!(media, %{media_files: [file("first.png")]}, opts)
      assert {:error, _} = Ash.update(media, %{media_files: [file("second.png")]}, opts)
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert {:ok, [bytes]} = MediaStore.stream(Media.Storage.key(updated), [])
      assert bytes == Files.png("first.png")
      assert Enum.all?(MediaStore.keys(), &String.contains?(&1, updated.storage_key))
    end

    test "a share card and the site icons use only this site's active media",
         %{site: site} = ctx do
      snapshot = SettingsState.snapshot()

      on_exit(fn ->
        SettingsState.restore(snapshot)
        SiteIcon.forget(site.id)
        File.rm_rf!(SiteIcon.dir(site.id))
      end)

      {:ok, media} = upload(ctx, "brand.png")
      assert nil == ShareCard.site_file(media.relative_path, create_site!().id)

      assert File.read!(ShareCard.site_file(media.relative_path, site.id)) ==
               Files.png("brand.png")

      {:ok, _} = Settings.put("site.favicon", media.relative_path, site_id: site.id)
      assert %{path: first} = SiteIcon.favicon(site.id)
      assert File.read!(first) == Files.png("brand.png")
      Plug.Upload.delete(first)
      assert %{path: second} = SiteIcon.favicon(site.id)
      assert File.read!(second) == Files.png("brand.png")
      assert {:ok, %{path: icon}} = SiteIcon.file(site.id, 180)
      assert File.regular?(icon)
      Ash.destroy!(media, actor: ctx.admin, tenant: site.id)
      assert nil == ShareCard.site_file(media.relative_path, site.id)
      assert nil == SiteIcon.favicon(site.id)
      assert :error == SiteIcon.file(site.id, 180)
    end

    test "a rewrite serves an active object and stops serving it on archive",
         %{site: site} = ctx do
      {:ok, media} = upload(ctx, "title.png")

      :ok =
        SiteState.save(%{
          id: site.id,
          name: site.name,
          host: site.host,
          priority: 0,
          active: true
        })

      on_exit(fn -> SiteState.delete(site.id) end)

      Ash.create!(Redirect, %{kind: :rewrite, from_path: "/title.png", to: media.relative_path},
        action: :create,
        tenant: site.id,
        authorize?: false
      )

      _handled = :sys.get_state(RedirectsState)

      assert %{status: 200, resp_body: bytes} =
               Redirects.redirect(Plug.Test.conn(:get, "/title.png"), site)

      assert bytes == Files.png("title.png")
      Ash.destroy!(media, actor: ctx.admin, tenant: site.id)
      assert %{status: 404} = Redirects.redirect(Plug.Test.conn(:get, "/title.png"), site)
    end

    test "the starter logo and sample library keep their object keys", %{site: site} do
      master = create_site!(master: true, active: true)
      MishkaCmsCore.Install.StarterContent.seed!(master)
      assert [logo] = Ash.read!(Media, tenant: master.id, authorize?: false)
      assert logo.storage_provider == MediaStore.id()
      assert %{status: 200} = request(:get, logo.relative_path)
      assert [picture | _] = MishkaCmsCore.Dev.SeedMedia.install(site.id)
      assert picture.storage_provider == MediaStore.id()
      assert %{status: 200} = request(:get, picture.relative_path)
    end

    test "a request cannot specify the provider or the object key", ctx do
      {:ok, media} = upload(ctx, "immutable.png")

      for key <- [:storage_provider, :storage_key, :stored_object] do
        assert {:error, _} =
                 Ash.update(media, %{key => Ash.UUID.generate()},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )
      end

      assert %{status: 200} = request(:get, media.relative_path)
    end

    test "a timed-out upload and a failed cleanup do not leave a public or untracked file", ctx do
      Process.put({MediaStore, :after_put}, fn -> {:error, :timeout} end)
      Process.put({MediaStore, :refuse_delete}, true)
      assert {:error, _} = upload(ctx, "timed-out.png")
      assert [] == Ash.read!(Media, tenant: ctx.site.id, authorize?: false)
      assert [_key] = MediaStore.keys()
      Process.delete({MediaStore, :refuse_delete})
      assert %{failure: 0, success: 1} = Oban.drain_queue(queue: :media)
      assert [] == MediaStore.keys()
    end

    test "a site cascade retires its active and archived objects but no other site's", ctx do
      site = create_site!()
      opts = [tenant: site.id, authorize?: false]

      for name <- ["active.png", "hidden.png"] do
        row = Ash.create!(Media, %{media_files: [file(name)]}, [action: :form_upload] ++ opts)
        if name == "hidden.png", do: Ash.destroy!(row, opts)
      end

      {:ok, kept} = upload(ctx, "active.png")
      assert {:error, _} = Ash.destroy(ctx.site, action: :permanent_destroy, authorize?: false)
      Ash.destroy!(site, action: :permanent_destroy, authorize?: false)
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert Enum.all?(MediaStore.keys(), &String.starts_with?(&1, ctx.site.id))
      assert %{status: 200} = request(:get, kept.relative_path)
    end

    test "a late cleanup job cannot delete an archived or restored version", ctx do
      {:ok, media} = upload(ctx, "kept.png")
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, _} = Media.Derivatives.make(ctx.site.id, media.relative_path)
      keys = Enum.sort(MediaStore.keys())

      archived = Ash.destroy!(media, [return_destroyed?: true] ++ opts)
      assert :ok = MediaPurgeWorker.enqueue(media)
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert Enum.sort(MediaStore.keys()) == keys

      assert :ok = MediaPurgeWorker.enqueue(media)
      archived |> Ash.Changeset.for_update(:unarchive, %{}, opts) |> Ash.update!()
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert %{status: 200} = request(:get, media.relative_path)
      assert Enum.sort(MediaStore.keys()) == keys
    end

    test "a conditional request cannot validate a missing original", ctx do
      {:ok, media} = upload(ctx, "missing.png")
      path = media.relative_path
      [tag] = Plug.Conn.get_resp_header(request(:get, path), "etag")
      assert :ok = MediaStore.delete(Media.Storage.key(media))
      assert %{status: 404} = request(:get, path, [{"if-none-match", tag}])
    end

    test "a variant renderer that outlives the file cannot leave orphaned variants", ctx do
      {:ok, media} = upload(ctx, "pending.png")

      Process.put({MediaStore, :after_put}, fn ->
        Ash.destroy!(media, action: :permanent_destroy, actor: ctx.admin, tenant: ctx.site.id)
        Oban.drain_queue(queue: :media)
        :ok
      end)

      Media.Derivatives.make(ctx.site.id, media.relative_path)
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert [] == MediaStore.keys()
    end

    test "a video streams requested bytes and retains the upload headers", ctx do
      {:ok, video} = upload(ctx, "movie.mp4")
      assert video.type == :videos
      path = video.relative_path

      assert %{status: 206, resp_body: part} =
               sent = request(:get, path, [{"range", "bytes=4-7"}])

      assert part == "ftyp"
      assert Plug.Conn.get_resp_header(sent, "content-range") == ["bytes 4-7/24"]
      assert Plug.Conn.get_resp_header(sent, "content-type") == ["video/mp4"]
      assert Plug.Conn.get_resp_header(sent, "x-content-type-options") == ["nosniff"]
      assert Plug.Conn.get_resp_header(sent, "cache-control") == ["private, no-cache"]
      assert %{status: 206, resp_body: "iso2"} = request(:get, path, [{"range", "bytes=-4"}])
      assert %{status: 206, resp_body: "iso2"} = request(:get, path, [{"range", "bytes=20-"}])
      assert %{status: 416} = request(:get, path, [{"range", "bytes=-0"}])

      assert %{status: 200} =
               request(:get, path, [{"range", "bytes=4-7"}, {"if-range", ~s("other")}])

      assert {:cancel, _} = Media.Derivatives.make(ctx.site.id, path)
    end

    test "refused content never reaches the provider", ctx do
      assert {:error, _} = upload(ctx, "fake.mp4.png")
      assert [] == MediaStore.keys()
    end

    test "a local row still has its file and path when a new provider is enabled", ctx do
      Application.put_env(:mishka_cms_core, :media_provider, "local")
      {:ok, media} = upload(ctx, "old.png")
      on_exit(fn -> Media.delete_file_from_storage(media.relative_path, ctx.site.id) end)
      Application.put_env(:mishka_cms_core, :media_provider, MediaStore.id())
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      updated = Ash.update!(media, %{media_files: [file("new.png")]}, opts)
      assert updated.storage_provider == "local"
      assert is_nil(updated.storage_key)
      assert media.relative_path == updated.relative_path
      refute Media.Delivery.call(Plug.Test.conn(:get, media.relative_path), []).halted
      assert {:ok, %{active: path}} = Media.storage_paths(media.relative_path, ctx.site.id)
      assert File.read!(path) == Files.png("new.png")
      assert [] == MediaStore.keys()
    end
  end

  defp request(method, path, headers \\ []) do
    conn =
      Enum.reduce(headers, Plug.Test.conn(method, path), fn {key, value}, conn ->
        Plug.Conn.put_req_header(conn, key, value)
      end)

    conn
    |> Media.Delivery.call([])
    |> then(fn conn -> if conn.halted, do: conn, else: Media.Derivatives.call(conn, []) end)
  end

  defp upload(%{site: site, admin: admin}, name) do
    Media
    |> Ash.Changeset.for_create(:form_upload, %{media_files: [file(name)]},
      actor: admin,
      tenant: site.id
    )
    |> Ash.create()
  end

  defp file(name) do
    path = Path.join(System.tmp_dir!(), "gervaz_#{Ash.UUID.generate()}_#{name}")
    bytes = if String.contains?(name, ".mp4"), do: Files.mp4(), else: Files.png(name)
    File.write!(path, bytes)
    on_exit(fn -> File.rm(path) end)
    %{path: path, client_name: name}
  end
end
