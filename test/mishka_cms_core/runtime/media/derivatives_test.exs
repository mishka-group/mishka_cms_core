# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaDerivativesTest do
  @moduledoc """
  The named variants of a media picture: made once by the `:media` job in a peer, served as files,
  and answered by the fallback with the original until they are there.

  Jobs are run with `Oban.drain_queue/1`, which returns once they are done. `async: false`: the
  static folder is application config.
  """
  use MishkaCmsCore.DataCase, async: false

  import Plug.Test

  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Derivatives
  alias MishkaCmsCore.Test.Pictures

  require Ash.Query

  doctest Derivatives, import: true

  defmodule Uploads do
    @moduledoc false
    use Plug.Builder

    plug Plug.Static,
      at: "/",
      from: {MishkaCmsCore.Runtime.Media, :static_dir, []},
      only: ~w(uploads),
      headers: {MishkaCmsCore.Runtime.ShareCard, :static_headers, []}

    plug MishkaCmsCore.Runtime.Media.Derivatives
    plug :not_found

    def not_found(conn, _opts), do: Plug.Conn.send_resp(conn, 404, "")
  end

  @made [:mishka_cms, :media, :derivatives, :stop]

  setup do
    dir = Path.join(System.tmp_dir!(), "media_variants_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      Application.delete_env(:mishka_cms_core, Derivatives)
      File.rm_rf(dir)
    end)

    site = create_site!()
    %{dir: dir, site: site, admin: create_user_with_permissions!(["*"], site_id: site.id)}
  end

  defp upload(site, admin, name, content) do
    path = Path.join(System.tmp_dir!(), "gervaz_#{System.unique_integer([:positive])}_#{name}")
    File.write!(path, content)
    on_exit(fn -> File.rm(path) end)

    Media
    |> Ash.ActionInput.for_action(
      :upload,
      %{file: Ash.Type.File.from_path(path), original_filename: name},
      actor: admin,
      tenant: site.id
    )
    |> Ash.run_action()
  end

  defp drain, do: Oban.drain_queue(queue: :media, with_scheduled: true, with_recursion: true)

  defp on_disk(dir, address), do: Path.join(dir, address)

  defp variant_files(dir, media) do
    {:ok, folder} = Derivatives.dir(media.site_id, media.relative_path)
    assert String.starts_with?(folder, dir)

    case File.ls(folder) do
      {:ok, names} -> Enum.sort(names)
      {:error, :enoent} -> []
    end
  end

  defp look(path) do
    {:ok, image} = Image.open(path)
    {:ok, findings} = Image.Privacy.scan(path)
    %{width: Image.width(image), height: Image.height(image), findings: findings}
  end

  defp get(path), do: Uploads.call(conn(:get, path), Uploads.init([]))

  describe "the job" do
    test "makes the six variants of a phone photo, at their sizes, with no metadata", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      :telemetry_test.attach_event_handlers(self(), [@made])
      photo = Pictures.jpeg(4000, 3000, gps: true, serials: true, artist: "Jane Doe")

      assert {:ok, media} = upload(site, admin, "photo.jpg", photo)
      assert %{success: 1} = drain()

      assert_received {@made, _ref, %{duration: _, bytes: bytes},
                       %{outcome: :ok, made: made, site_id: site_id}}

      assert site_id == site.id
      assert Enum.sort(made) == [:large, :medium, :og, :small, :thumb, :tiny]
      assert bytes > 0

      assert variant_files(dir, media) ==
               ~w(large.webp medium.webp og.jpg small.webp thumb.webp tiny.webp)

      sizes =
        Map.new(Derivatives.variants(), fn {name, _spec} ->
          {name, look(on_disk(dir, Derivatives.url(media.relative_path, name)))}
        end)

      assert %{width: 96, height: 96} = sizes.tiny
      assert %{width: 320, height: 320} = sizes.thumb
      assert %{width: 480, height: 360} = sizes.small
      assert %{width: 960, height: 720} = sizes.medium
      assert %{width: 1920, height: 1440} = sizes.large
      assert %{width: 1200, height: 630} = sizes.og
      assert Enum.all?(sizes, fn {_name, %{findings: findings}} -> findings == [] end)

      og = on_disk(dir, Derivatives.url(media.relative_path, :og))
      assert <<0xFF, 0xD8, 0xFF, _::binary>> = File.read!(og)
    end

    test "never makes a small picture bigger, except og", %{dir: dir, site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "small.png", Pictures.png(300, 200))
      assert %{success: 1} = drain()

      for name <- [:small, :medium, :large] do
        assert %{width: 300, height: 200} =
                 look(on_disk(dir, Derivatives.url(media.relative_path, name)))
      end

      og = on_disk(dir, Derivatives.url(media.relative_path, :og))
      assert %{width: 1200, height: 630, findings: []} = look(og)
      assert <<0xFF, 0xD8, 0xFF, _::binary>> = File.read!(og)
    end

    test "turns a photo the way its EXIF says", %{dir: dir, site: site, admin: admin} do
      assert {:ok, media} =
               upload(site, admin, "turned.jpg", Pictures.jpeg(400, 300, orientation: 6))

      assert %{success: 1} = drain()

      assert %{width: 300, height: 400} =
               look(on_disk(dir, Derivatives.url(media.relative_path, :small)))
    end

    test "gives an animation only its cropped variants; the others answer with the original", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "moving.gif", Pictures.gif(200, 100, frames: 3))
      assert %{success: 1} = drain()

      assert variant_files(dir, media) == ~w(og.jpg thumb.webp tiny.webp)

      conn = get(Derivatives.url(media.relative_path, :large))
      assert conn.status == 302
      assert Plug.Conn.get_resp_header(conn, "location") == [media.relative_path]
    end

    test "starts nothing for a document", %{site: site, admin: admin} do
      assert {:ok, _media} = upload(site, admin, "notes.pdf", "%PDF-1.7\n")
      assert %{success: 0, failure: 0} = drain()
    end

    test "a second run writes nothing", %{site: site, admin: admin} do
      :telemetry_test.attach_event_handlers(self(), [@made])
      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48))
      assert %{success: 1} = drain()
      assert_received {@made, _ref, _measures, %{made: [_ | _]}}

      assert {:ok, []} = Derivatives.make(site.id, media.relative_path)
      assert_received {@made, _ref, %{bytes: 0}, %{made: [], outcome: :ok}}
    end

    test "a source cut short is refused, and no variant file is left behind", %{dir: dir} do
      jpeg = Pictures.jpeg(640, 480)
      source = Path.join(dir, "cut.jpg")
      File.write!(source, binary_part(jpeg, 0, div(byte_size(jpeg), 2)))
      out = Path.join(dir, "cut_variants")

      assert {:error, _truncated} =
               MishkaCmsCore.Runtime.Media.Inspect.variants(source, out, Derivatives.variants())

      assert File.ls!(out) == []
    end

    test "a peer that dies leaves the node up; the job is retried, then discarded, and the address still answers",
         %{site: site, admin: admin} do
      Application.put_env(:mishka_cms_core, Derivatives,
        renderer: {MishkaCmsCore.Test.PeerProbe, :halt_variants}
      )

      suite_mode = Application.fetch_env!(:mishka_cms_core, MishkaCmsCore.Isolated)
      Application.put_env(:mishka_cms_core, MishkaCmsCore.Isolated, mode: :peer)
      on_exit(fn -> Application.put_env(:mishka_cms_core, MishkaCmsCore.Isolated, suite_mode) end)

      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48))
      assert %{discard: 1} = drain()

      assert [%{state: "discarded", attempt: 3}] =
               Oban.Job
               |> Ecto.Query.where(worker: "MishkaCmsCore.Runtime.Workers.MediaDerivativesWorker")
               |> MishkaCmsCore.Repo.all()

      assert get(Derivatives.url(media.relative_path, :thumb)).status == 302
    end
  end

  describe "the fallback" do
    test "answers 302 to the original, not to be kept, until the file is there; then the file", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "a.jpg", Pictures.jpeg(800, 600))
      address = Derivatives.url(media.relative_path, :thumb)

      before = get(address)
      assert before.status == 302
      assert Plug.Conn.get_resp_header(before, "location") == [media.relative_path]
      assert Plug.Conn.get_resp_header(before, "cache-control") == ["no-store"]

      assert %{success: 1} = drain()

      served = get(address)
      assert served.status == 200
      assert Plug.Conn.get_resp_header(served, "content-type") == ["image/webp"]
      assert Plug.Conn.get_resp_header(served, "x-content-type-options") == ["nosniff"]

      og = get(Derivatives.url(media.relative_path, :og))
      assert Plug.Conn.get_resp_header(og, "content-type") == ["image/jpeg"]
    end

    test "passes on anything that is not a variant of a media picture", %{site: site} do
      id = site.id

      for path <- [
            "/uploads/#{id}/variants//evil.com/a.jpg/thumb.webp",
            "/uploads/#{id}/variants/../../etc/a.jpg/thumb.webp",
            "/uploads/#{id}/variants/news/..%2F..%2Fa.jpg/thumb.webp",
            "/uploads/#{id}/variants/news%2F..%2Fa.jpg/thumb.webp",
            "/uploads/not-a-uuid/variants/news/a.jpg/thumb.webp",
            "/uploads/#{id}/variants/news/a.jpg/poster.webp",
            "/uploads/#{id}/variants/news/a.jpg/thumb.jpg",
            "/uploads/#{id}/variants/news/a.svg/thumb.webp",
            "/uploads/#{id}/variants/news/a.pdf/thumb.webp",
            "/uploads/#{id}/variants/thumb.webp",
            "/uploads/#{id}/forms/a.jpg",
            "/uploads/#{id}/share/a.jpg",
            "/uploads/#{id}/icons/a.png"
          ] do
        conn = Derivatives.call(conn(:get, path), Derivatives.init([]))
        refute conn.halted, "#{path} was answered with #{conn.status}"
        assert Plug.Conn.get_resp_header(conn, "location") == []
      end

      sent_as = "//evil.com/uploads/#{id}/variants/news/a.jpg/thumb.webp"
      conn = %{conn(:get, "/") | request_path: sent_as, path_info: Path.split(sent_as) -- ["/"]}
      refute Derivatives.call(conn, Derivatives.init([])).halted
    end

    test "answers a HEAD as a GET and leaves a POST alone", %{site: site} do
      address = "/uploads/#{site.id}/variants/news/a.jpg/thumb.webp"

      assert Uploads.call(conn(:head, address), []).status == 302
      assert Uploads.call(conn(:post, address), []).status == 404
    end
  end

  describe "a picture's files follow its row" do
    test "a replace removes the old variants at once, and the job writes the new ones", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48, color: [200, 0, 0]))
      assert %{success: 1} = drain()
      thumb = on_disk(dir, Derivatives.url(media.relative_path, :thumb))
      old = File.read!(thumb)

      staged = Path.join(System.tmp_dir!(), "gervaz_#{System.unique_integer([:positive])}_a.png")
      File.write!(staged, Pictures.png(64, 48, color: [0, 0, 200]))

      assert {:ok, replaced} =
               media
               |> Ash.Changeset.for_update(
                 :update,
                 %{media_files: [%{"path" => staged, "client_name" => "a.png"}]},
                 actor: admin,
                 tenant: site.id
               )
               |> Ash.update()

      assert replaced.relative_path == media.relative_path
      refute File.exists?(thumb)

      assert %{success: 1} = drain()
      assert File.read!(thumb) != old
    end

    test "archive and permanent delete leave no variant; a restore makes them again", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48))
      assert %{success: 1} = drain()
      assert [_ | _] = variant_files(dir, media)

      :ok = Ash.destroy!(media, action: :destroy, actor: admin, tenant: site.id)
      assert variant_files(dir, media) == []

      archived =
        Media
        |> Ash.Query.for_read(:archived, %{}, actor: admin, tenant: site.id)
        |> Ash.read_one!()

      {:ok, _restored} =
        archived
        |> Ash.Changeset.for_update(:unarchive, %{}, actor: admin, tenant: site.id)
        |> Ash.update()

      assert %{success: 1} = drain()
      assert length(variant_files(dir, media)) == 6

      restored = Ash.get!(Media, media.id, tenant: site.id, authorize?: false)

      :ok =
        Ash.destroy!(restored, action: :destroy, actor: admin, tenant: site.id)

      archived =
        Media
        |> Ash.Query.for_read(:archived, %{}, actor: admin, tenant: site.id)
        |> Ash.read_one!()

      :ok = Ash.destroy!(archived, action: :permanent_destroy, actor: admin, tenant: site.id)
      assert variant_files(dir, media) == []
      assert Path.wildcard(Path.join([dir, "uploads", site.id, "variants", "**", "*.*"])) == []
    end
  end

  describe "an archived picture" do
    defp archive!(media, admin) do
      :ok = Ash.destroy!(media, action: :destroy, actor: admin, tenant: media.site_id)

      Media
      |> Ash.Query.for_read(:archived, %{}, actor: admin, tenant: media.site_id)
      |> Ash.Query.filter(id == ^media.id)
      |> Ash.Query.load(:archived_data_url)
      |> Ash.read_one!()
    end

    defp archived_files(dir, site) do
      Path.wildcard(Path.join([dir, "uploads_archived", site.id, "**", "*.*"]))
    end

    test "is shown by a copy of its thumb variant, a few KB, never by the whole file", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      photo = Pictures.jpeg(1600, 1000, gps: true)
      assert {:ok, media} = upload(site, admin, "photo.jpg", photo)
      assert %{success: 1} = drain()
      thumb = File.read!(on_disk(dir, Derivatives.url(media.relative_path, :thumb)))

      archived = archive!(media, admin)

      assert archived.archived_data_url == "data:image/webp;base64," <> Base.encode64(thumb)
      assert byte_size(archived.archived_data_url) < 16_000

      assert Media.get_archived_image_data_uri(media.relative_path, site.id, "jpg") ==
               archived.archived_data_url
    end

    test "a restore and a permanent delete take its thumbnail with it", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48))
      assert %{success: 1} = drain()

      archived = archive!(media, admin)
      assert length(archived_files(dir, site)) == 2

      {:ok, restored} =
        archived
        |> Ash.Changeset.for_update(:unarchive, %{}, actor: admin, tenant: site.id)
        |> Ash.update()

      assert archived_files(dir, site) == []
      assert %{success: 1} = drain()

      archived = archive!(restored, admin)
      assert length(archived_files(dir, site)) == 2

      :ok = Ash.destroy!(archived, action: :permanent_destroy, actor: admin, tenant: site.id)
      assert archived_files(dir, site) == []
    end

    test "with no variants yet has no thumbnail, and its table cell shows the icon", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "a.png", Pictures.png(64, 48))

      archived = archive!(media, admin)
      assert archived.archived_data_url == nil
    end
  end

  describe "backfill/1" do
    test "makes the missing files of a site's pictures and nothing else; a second run writes nothing",
         %{dir: dir, site: site, admin: admin} do
      :telemetry_test.attach_event_handlers(self(), [@made])

      assert {:ok, a} = upload(site, admin, "a.png", Pictures.png(64, 48))
      assert {:ok, b} = upload(site, admin, "b.jpg", Pictures.jpeg(64, 48))
      assert {:ok, _doc} = upload(site, admin, "c.pdf", "%PDF-1.7\n")
      assert %{success: 2} = drain()

      {:ok, folder} = Derivatives.dir(site.id, a.relative_path)
      File.rm_rf!(folder)
      File.rm!(on_disk(dir, Derivatives.url(b.relative_path, :og)))

      :ok = Derivatives.backfill(site.id)
      assert %{success: 2} = drain()
      assert length(variant_files(dir, a)) == 6
      assert length(variant_files(dir, b)) == 6

      made =
        for _job <- 1..4 do
          assert_received {@made, _ref, _measures, %{path: path, made: made}}
          {path, made}
        end

      assert {b.relative_path, [:og]} in made
      assert Enum.any?(made, &match?({path, [_, _, _, _, _, _]} when path == a.relative_path, &1))

      :ok = Derivatives.backfill(site.id)
      assert %{success: 2} = drain()
      assert_received {@made, _ref, %{bytes: 0}, %{made: []}}
      assert_received {@made, _ref, %{bytes: 0}, %{made: []}}
    end
  end

  describe "attributes/2" do
    test "names each file at its real width, and the picture's own size", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "wide.png", Pictures.png(700, 500))
      assert %{success: 1} = drain()

      assert %{"srcset" => srcset, "width" => 700, "height" => 500, "src" => src} =
               Derivatives.attributes(media)

      assert src == Derivatives.url(media.relative_path, :medium)

      entries =
        for entry <- String.split(srcset, ", ") do
          [address, width] = String.split(entry, " ")
          {address, String.to_integer(String.trim_trailing(width, "w"))}
        end

      assert [_first, _second] = entries

      for {address, width} <- entries,
          do: assert(look(on_disk(dir, address)).width == width, address)
    end

    # Only an animation's cropped variants are made, so a srcset naming small, medium or large would
    # be three 302s to the original on every visit. It is drawn from the original itself.
    test "an animation is drawn from its original, so nothing it names answers a 302", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "moving.gif", Pictures.gif(200, 100, frames: 3))
      assert %{success: 1} = drain()
      assert %{width: 200, height: 100, frames: 3} = media.dimensions

      attributes = Derivatives.attributes(media)

      assert %{"src" => src, "width" => 200, "height" => 100} = attributes
      assert src == media.relative_path
      refute Map.has_key?(attributes, "srcset")
      refute Map.has_key?(attributes, "sizes")
      assert get(src).status == 200
    end

    test "a still picture keeps no frames in its dimensions", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "still.gif", Pictures.gif(200, 100))
      assert media.dimensions == %{width: 200, height: 100, unit: "px"}
    end
  end

  describe "url/3" do
    test "reads no database and no disk", %{dir: dir, site: site} do
      ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_cms_core, :repo, :query]])
      File.rm_rf!(dir)
      path = "/uploads/#{site.id}/media/news/never-stored.jpg"

      assert Derivatives.url(path, :thumb) ==
               "/uploads/#{site.id}/variants/news/never-stored.jpg/thumb.webp"

      refute_received {[:mishka_cms_core, :repo, :query], ^ref, _measures, _meta}
    end

    test "hands the address to a delivery module when one is set", %{site: site} do
      defmodule Cdn do
        @moduledoc false
        @behaviour MishkaCmsCore.Runtime.Media.Derivatives
        @impl true
        def url(path, {variant, spec}, _opts),
          do: "https://cdn.example.com#{path}?w=#{spec[:width]}&n=#{variant}"
      end

      Application.put_env(:mishka_cms_core, Derivatives, delivery: Cdn)
      path = "/uploads/#{site.id}/media/news/a.jpg"

      assert Derivatives.url(path, :thumb) ==
               "https://cdn.example.com/uploads/#{site.id}/media/news/a.jpg?w=320&n=thumb"

      assert Derivatives.url("https://example.com/a.jpg", :thumb) == "https://example.com/a.jpg"
    end
  end
end
