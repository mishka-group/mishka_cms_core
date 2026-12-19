# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.ProviderTest.S3Settings do
  @moduledoc "The S3 provider's settings, registered even where AshStorage is not installed."
  def definitions, do: MishkaCmsCore.Runtime.Media.Providers.S3.settings()
end

defmodule MishkaCmsCore.Runtime.Media.ProviderTest do
  use MishkaCmsCore.DataCase, async: false
  use Oban.Testing, repo: MishkaCmsCore.Repo

  alias MishkaCmsCore.Runtime.{Media, Redirect, Redirects, ShareCard, SiteIcon}
  alias MishkaCmsCore.Runtime.Media.Providers.S3
  alias MishkaCmsCore.Runtime.States.{RedirectsState, SettingsState, SiteState}
  alias MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload
  alias MishkaCmsCore.Runtime.Workers.MediaPurgeWorker
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Files
  alias MishkaCmsCore.Test.Plugins.{MediaEvents, MediaStore}
  alias MishkaInstaller.Event.{Event, EventHandler}

  @storage [:mishka_cms, :media, :storage, :stop]
  @purge [:mishka_cms, :media, :purge, :stop]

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
    on_exit(fn -> Media.Provider.delete(local, site.id, key) end)
    assert :ok = Media.Provider.put(local, site.id, key, file.path, "image/png")
    assert {:ok, size} = Media.Provider.head(local, site.id, key)
    assert size == byte_size(Files.png("local.png"))
    assert {:ok, chunks} = Media.Provider.stream(local, site.id, key, range: {1, 3})
    assert Enum.join(chunks) == binary_part(Files.png("local.png"), 1, 3)
    assert {:error, :unsupported} = Media.Provider.presign(local, site.id, key, expires_in: 60)
    assert :ok = Media.Provider.delete(local, site.id, key)
    assert :ok = Media.Provider.delete(local, site.id, key)
    assert {:error, :not_found} = Media.Provider.head(local, site.id, key)

    assert {:error, _} =
             Media.Provider.put(
               local,
               site.id,
               "#{site.id}/media/../../../outside",
               file.path,
               "image/png"
             )

    assert {:error, :not_own_file} =
             Media.Provider.put(local, create_site!().id, key, file.path, "image/png")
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
      assert {:ok, [bytes]} = MediaStore.stream(ctx.site.id, key, [])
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
      assert {:ok, [bytes]} = MediaStore.stream(ctx.site.id, Media.Storage.key(updated), [])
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
      assert {:ok, [bytes]} = MediaStore.stream(ctx.site.id, Media.Storage.key(updated), [])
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
      assert :ok = MediaStore.delete(ctx.site.id, Media.Storage.key(media), [])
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
      assert Plug.Conn.get_resp_header(sent, "cache-control") == ["public, max-age=300"]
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

    test "an object stored by a write that never commits is removed by its reservation", ctx do
      Process.put({MediaStore, :after_put}, fn -> throw(:process_gone) end)
      assert catch_throw(upload(ctx, "lost.png")) == :process_gone
      assert [] == Ash.read!(Media, tenant: ctx.site.id, authorize?: false)
      assert [key] = MediaStore.keys()

      assert [%{args: %{"storage_key" => reserved}, scheduled_at: at}] =
               all_enqueued(worker: MediaPurgeWorker)

      assert key == "#{ctx.site.id}/media/#{reserved}/original"
      assert DateTime.compare(at, DateTime.utc_now()) == :gt

      :telemetry_test.attach_event_handlers(self(), [@purge])
      assert %{success: 1} = Oban.drain_queue(queue: :media, with_scheduled: true)
      assert_received {@purge, _ref, _measures, %{outcome: :purged}}
      assert [] == MediaStore.keys()
    end

    test "a committed upload outlives its reservation", ctx do
      {:ok, media} = upload(ctx, "kept.png")
      assert [%{args: %{"storage_key" => key}}] = all_enqueued(worker: MediaPurgeWorker)
      assert key == media.storage_key
      site_id = ctx.site.id
      :telemetry_test.attach_event_handlers(self(), [@purge])
      assert %{failure: 0} = Oban.drain_queue(queue: :media, with_scheduled: true)
      assert_received {@purge, _ref, _measures, %{site_id: ^site_id, outcome: :owned}}
      assert Media.Storage.key(media) in MediaStore.keys()
    end

    test "every provider call is a telemetry span with its provider, operation and site", ctx do
      site_id = ctx.site.id
      :telemetry_test.attach_event_handlers(self(), [@storage])
      {:ok, media} = upload(ctx, "measured.png")

      assert_received {@storage, _ref, %{duration: _},
                       %{provider: "memory", operation: :put, site_id: ^site_id, outcome: :ok}}

      assert %{status: 200} = request(:head, media.relative_path)
      assert_received {@storage, _ref, _measures, %{operation: :head, site_id: ^site_id}}

      assert :ok = MediaStore.delete(site_id, Media.Storage.key(media), [])
      assert %{status: 404} = request(:head, media.relative_path)

      assert_received {@storage, _ref, _measures,
                       %{operation: :head, site_id: ^site_id, outcome: :not_found}}
    end

    test "a private favicon is read from the store once, however often it is asked for",
         %{site: site} = ctx do
      snapshot = SettingsState.snapshot()

      on_exit(fn ->
        SettingsState.restore(snapshot)
        SiteIcon.forget(site.id)
        File.rm_rf!(SiteIcon.dir(site.id))
      end)

      {:ok, media} = upload(ctx, "favicon.png")
      {:ok, _} = Settings.put("site.favicon", media.relative_path, site_id: site.id)
      SiteIcon.forget(site.id)
      :telemetry_test.attach_event_handlers(self(), [@storage])

      for _request <- 1..5 do
        assert %{path: path} = SiteIcon.favicon(site.id)
        assert File.read!(path) == Files.png("favicon.png")
      end

      assert reads(site.id) == 1
    end

    test "a page of archived pictures reads their thumbnails in one load, not at render",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      archived =
        for name <- ["one.png", "two.png", "three.png"] do
          {:ok, media} = upload(ctx, name)
          {:ok, _made} = Media.Derivatives.make(ctx.site.id, media.relative_path)
          Ash.destroy!(media, [return_destroyed?: true] ++ opts)
        end

      assert :archived_data_url in MishkaGervaz.Resource.Info.Table.all_preloads(Media, false)
      :telemetry_test.attach_event_handlers(self(), [@storage])
      loaded = Ash.load!(archived, :archived_data_url, opts)
      assert Enum.all?(loaded, &match?("data:image/webp;base64," <> _, &1.archived_data_url))
      assert reads(ctx.site.id) == 3
    end

    test "an open site's object is cached the site's time, a closed site's only privately",
         %{site: site} = ctx do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      {:ok, media} = upload(ctx, "cached.png")

      assert ["public, max-age=300"] ==
               :get |> request(media.relative_path) |> Plug.Conn.get_resp_header("cache-control")

      {:ok, _} = Settings.put(Media.CacheControl.setting_key(), 60, site_id: site.id)

      assert ["public, max-age=60"] ==
               :get |> request(media.relative_path) |> Plug.Conn.get_resp_header("cache-control")

      {:ok, _} = Settings.put("cms.offline", true, site_id: site.id)

      assert ["private, no-cache"] ==
               :get |> request(media.relative_path) |> Plug.Conn.get_resp_header("cache-control")
    end

    test "a weak tag, a list of tags and * each validate the cached copy", ctx do
      {:ok, media} = upload(ctx, "tags.png")
      path = media.relative_path
      [tag] = Plug.Conn.get_resp_header(request(:get, path), "etag")

      for header <- ["W/" <> tag, ~s("other", #{tag}), ~s(W/"other",W/#{tag}), "*"] do
        assert %{status: 304} = request(:get, path, [{"if-none-match", header}]), header
      end

      assert %{status: 200} = request(:get, path, [{"if-none-match", ~s("other")}])
    end

    test "a site stores its new uploads with the provider it picked, another site keeps local",
         ctx do
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      Application.put_env(:mishka_cms_core, :media_provider, "local")
      {:ok, _} = Settings.put(Media.Provider.setting_key(), "memory", site_id: ctx.site.id)

      assert {:ok, MediaStore} = Media.Provider.for_site(ctx.site.id)
      assert {:ok, media} = upload(ctx, "picked.png")
      assert media.storage_provider == "memory"

      other = create_site!()
      admin = create_user_with_permissions!(["*"], site_id: other.id)
      assert {:ok, local} = upload(%{site: other, admin: admin}, "own.png")
      on_exit(fn -> Media.delete_file_from_storage(local.relative_path, other.id) end)
      assert local.storage_provider == "local"

      {:ok, _} = Settings.put(Media.Provider.setting_key(), "gone", site_id: ctx.site.id)
      assert {:error, :unknown_provider} = Media.Provider.for_site(ctx.site.id)
      assert {:error, _} = upload(ctx, "refused.png")
    end

    test "an agent replaces a file from base64 text and the address stays", ctx do
      {:ok, media} = upload(ctx, "agent.png")
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      content = Base.encode64(Files.png("replaced.png"))

      assert {:ok, replaced} =
               MishkaCmsCore.Runtime.replace_media_content(media.id, content, "agent.png", opts)

      assert replaced.relative_path == media.relative_path
      refute replaced.storage_key == media.storage_key

      assert {:ok, [bytes]} =
               MediaStore.stream(ctx.site.id, Media.Storage.key(replaced), [])

      assert bytes == Files.png("replaced.png")

      other = create_site!()
      stranger = create_user_with_permissions!(["*"], site_id: other.id)

      assert {:error, _} =
               MishkaCmsCore.Runtime.replace_media_content(media.id, content, "agent.png",
                 actor: stranger,
                 tenant: other.id
               )
    end
  end

  describe "the media events plugins hear after a commit" do
    setup do
      MediaStore.start!()
      Application.put_env(:mishka_cms_core, :media_provider, MediaStore.id())
      Process.register(self(), :__media_event_probe__)

      for {module, event} <- MediaEvents.probes() do
        {:ok, _} =
          Event.write(%{
            name: module,
            event: event,
            extension: :mishka_installer,
            status: :started
          })

        :ok = EventHandler.do_compile(event, :start, false)
      end

      on_exit(fn ->
        MediaStore.stop()
        for {module, _event} <- MediaEvents.probes(), do: Event.unregister(:name, module, false)
      end)

      :ok
    end

    test "uploaded, replaced, archived, restored and purged", ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, media} = upload(ctx, "story.png")
      id = media.id
      site_id = ctx.site.id
      assert_received {:media_event, :form_upload, ^id, %{site_id: ^site_id}}

      replaced = Ash.update!(media, %{media_files: [file("story.png")]}, opts)
      assert_received {:media_event, :replace, ^id, %{site_id: ^site_id}}

      renamed = Ash.update!(replaced, %{description: "no new file"}, opts)
      refute_received {:media_event, :replace, ^id, _meta}

      archived = Ash.destroy!(renamed, [return_destroyed?: true] ++ opts)
      assert_received {:media_event, :destroy, ^id, _meta}

      restored = archived |> Ash.Changeset.for_update(:unarchive, %{}, opts) |> Ash.update!()
      assert_received {:media_event, :unarchive, ^id, _meta}

      restored |> Ash.Changeset.for_destroy(:permanent_destroy, %{}, opts) |> Ash.destroy!()
      assert %{failure: 0} = Oban.drain_queue(queue: :media)
      assert_received {:media_event, :purge, ^id, %{site_id: ^site_id}}
    end

    @tag skip:
           not Code.ensure_loaded?(MishkaInstaller.Event.Discovery) and
             "needs a mishka_installer with Discovery"
    test "Discovery finds the replace and purge events where they are fired" do
      discovery = Module.concat(MishkaInstaller.Event, Discovery)

      beams =
        for module <- [Media, ProcessFileUpload, MediaPurgeWorker] do
          {^module, binary, _file} = :code.get_object_code(module)
          {:mishka_cms_core, binary}
        end

      found = discovery.scan(beams: beams)

      for {event, module} <- [
            {Media.replace_event(), ProcessFileUpload},
            {Media.purge_event(), MediaPurgeWorker}
          ] do
        assert %{modules: modules} = Enum.find(found, &(&1.event == event)), "#{event} not found"
        assert module in modules
      end

      assert Media.replace_event() == "cms_core:media:after_replace"
      assert Media.purge_event() == "cms_core:media:after_purge"
    end
  end

  describe "the S3 provider's options" do
    setup %{site: site} do
      snapshot = SettingsState.snapshot()
      previous = Application.fetch_env(:mishka_cms_core, S3)

      on_exit(fn ->
        SettingsState.restore(snapshot)

        case previous do
          {:ok, value} -> Application.put_env(:mishka_cms_core, S3, value)
          :error -> Application.delete_env(:mishka_cms_core, S3)
        end
      end)

      providers = Application.get_env(:mishka_cms_core, :settings_providers, [])
      Application.put_env(:mishka_cms_core, :settings_providers, [__MODULE__.S3Settings])
      Settings.load_definitions()

      on_exit(fn ->
        Application.put_env(:mishka_cms_core, :settings_providers, providers)
        Settings.load_definitions()
      end)

      Application.delete_env(:mishka_cms_core, S3)
      %{site_id: site.id}
    end

    test "a site with no bucket and no deployment bucket is not ready", %{site_id: site_id} do
      refute S3.ready?(site_id)
      assert {:error, :not_ready} = S3.options(site_id)
    end

    test "a site's own bucket and keys are used whole, with the developer's read limits", %{
      site_id: site_id
    } do
      Application.put_env(:mishka_cms_core, S3,
        bucket: "deployment-bucket",
        read_pool_size: 8,
        read_pool_timeout: 1500
      )

      for {key, value} <- [
            {"media.s3.bucket", "site-media"},
            {"media.s3.region", "eu-west-1"},
            {"media.s3.prefix", "library/"},
            {"media.s3.access_key_id", "AKIA-SITE"},
            {"media.s3.secret_access_key", "site-secret"}
          ] do
        {:ok, _} = Settings.put(key, value, site_id: site_id)
      end

      assert {:ok, options} = S3.options(site_id)
      assert options[:bucket] == "site-media"
      assert options[:region] == "eu-west-1"
      assert options[:prefix] == "library/"
      assert options[:access_key_id] == "AKIA-SITE"
      assert options[:secret_access_key] == "site-secret"
      assert {options[:read_pool_size], options[:read_pool_timeout]} == {8, 1500}
      refute Keyword.has_key?(options, :endpoint_url)
      assert S3.ready?(site_id)
    end

    test "a site's bucket without its own keys is not ready, never the deployment's keys", %{
      site_id: site_id
    } do
      {:ok, _} = Settings.put("media.s3.bucket", "site-media", site_id: site_id)
      assert {:error, :not_ready} = S3.options(site_id)
    end

    test "the read limits default to AshStorage's and a bad bucket name is refused" do
      assert {:ok, %{read_pool_size: 50, read_pool_timeout: 5000}} =
               S3.builder(%{bucket: "media-bucket"})

      for bucket <- ["UPPER", "a", "has space", "-dash-first"] do
        assert {:error, _} = S3.builder(%{bucket: bucket}), bucket
      end

      assert {:error, _} = S3.builder(%{bucket: "media-bucket", read_pool_size: 0})
    end

    test "the Media tab draws the bucket fields only while S3 is the chosen provider" do
      fields = S3.settings()
      assert Enum.all?(fields, &(&1.category == "media" and &1.scope == :site))

      shown =
        Enum.map(fields, &Settings.shown_when(&1, Media.Provider.setting_key(), S3.id()))

      assert Enum.all?(shown, &Settings.visible?(&1, %{"media.provider" => "s3"}))
      refute Enum.any?(shown, &Settings.visible?(&1, %{"media.provider" => "local"}))

      secrets = for %{type: :secret, key: key} <- fields, do: key
      assert secrets == ["media.s3.access_key_id", "media.s3.secret_access_key"]

      endpoint = Enum.find(fields, &(&1.key == "media.s3.endpoint_url"))
      assert {:error, _sentence} = endpoint.validate.("http://127.0.0.1:9000")
      assert {:ok, ""} = endpoint.validate.("")
    end

    test "only a master sets a site's endpoint, a site admin the rest of its bucket", %{
      site_id: site_id
    } do
      endpoint = "media.s3.endpoint_url"
      master = create_user_with_permissions!(["admin:dashboard:setting"])
      admin = create_user_with_permissions!(["admin:dashboard:setting"], site_id: site_id)

      assert {:ok, %{saved: [^endpoint]}} =
               MishkaCmsCore.Runtime.master_put_site_settings(
                 site_id,
                 %{endpoint => "https://s3.example.com"},
                 actor: master
               )

      assert {:error, %Ash.Error.Invalid{errors: [refusal]}} =
               MishkaCmsCore.Runtime.put_site_settings(
                 %{endpoint => "https://other.example.com", "media.s3.bucket" => "site-media"},
                 actor: admin,
                 tenant: site_id
               )

      assert refusal.message == "is set by a master"
      assert {:error, _forbidden} = Settings.put_as(admin, endpoint, "https://other.example.com")

      assert {:ok, %{saved: ["media.s3.bucket"]}} =
               MishkaCmsCore.Runtime.put_site_settings(%{"media.s3.bucket" => "site-media"},
                 actor: admin,
                 tenant: site_id
               )

      assert Settings.get_own(endpoint, nil, site_id) == "https://s3.example.com"
      assert Settings.get_own("media.s3.bucket", nil, site_id) == "site-media"

      {:ok, answer} =
        MishkaCmsCore.Runtime.read_site_settings(%{category: "media"},
          actor: admin,
          tenant: site_id
        )

      editable = Map.new(answer.settings, &{&1.key, &1.editable})

      assert %{^endpoint => false, "media.s3.bucket" => true, "media.s3.region" => true} =
               editable
    end
  end

  defp reads(site_id) do
    receive do
      {@storage, _ref, _measures, %{operation: :stream, site_id: ^site_id}} -> 1 + reads(site_id)
    after
      0 -> 0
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
