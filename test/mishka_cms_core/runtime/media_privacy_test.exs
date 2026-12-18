# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaPrivacyTest do
  @moduledoc """
  What an uploaded picture gives away once it is published, by the site's `media.privacy`
  setting: an original is served as stored, so a phone photo would hand every visitor where it was
  taken, the camera's serial numbers and a copy of the picture before it was cropped.

  `async: false`: the static folder is application config and settings go through the shared
  cache.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime.{FileSignature, Media}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Pictures

  @sensitive [:location, :device_id, :tracking_id, :hidden_data]

  setup do
    dir = Path.join(System.tmp_dir!(), "media_privacy_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)
    snapshot = SettingsState.snapshot()

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      SettingsState.restore(snapshot)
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

  defp stored(dir, %{relative_path: "/uploads/" <> relative}),
    do: Path.join([dir, "uploads", relative])

  defp kinds(path) do
    {:ok, findings} = Image.Privacy.scan(path)
    findings |> Enum.map(& &1.kind) |> Enum.uniq()
  end

  defp mode!(site, mode), do: {:ok, _} = Settings.put("media.privacy", mode, site_id: site.id)

  @phone [gps: true, artist: "Jane Doe", serials: true, thumbnail: true]

  describe "remove_sensitive, the default" do
    test "stores a phone photo without its location, serials and thumbnail", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      photo = Pictures.jpeg(64, 48, @phone)
      assert [_ | _] = kinds_of(photo) -- [:person]

      assert {:ok, media} = upload(site, admin, "phone.jpg", photo)
      path = stored(dir, media)

      assert kinds(path) -- @sensitive == kinds(path)
      assert :person in kinds(path), "the artist is not sensitive and is kept"
      assert media.size == File.stat!(path).size
      assert FileSignature.matches?(path, ".jpg")
    end

    test "stores a photo with nothing sensitive byte for byte", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      photo = Pictures.jpeg(64, 48, artist: "Jane Doe")

      assert {:ok, media} = upload(site, admin, "clean.jpg", photo)
      assert :crypto.hash(:sha256, File.read!(stored(dir, media))) == :crypto.hash(:sha256, photo)
    end

    test "keeps the orientation, so the picture still shows upright", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} =
               upload(
                 site,
                 admin,
                 "turned.jpg",
                 Pictures.jpeg(64, 48, [orientation: 6] ++ @phone)
               )

      assert %{width: 48, height: 64} = media.dimensions

      {:ok, image} = Image.open(stored(dir, media))
      assert {:ok, 6} = Vix.Vips.Image.header_value(image, "orientation")
    end

    test "keeps a Display P3 photo's colour profile", %{dir: dir, site: site, admin: admin} do
      photo = Pictures.jpeg(64, 48, [icc: :p3] ++ @phone)

      assert {:ok, media} = upload(site, admin, "p3.jpg", photo)
      {:ok, image} = Image.open(stored(dir, media))
      {:ok, original} = Image.open(photo)

      assert {:ok, profile} = Vix.Vips.Image.header_value(image, "icc-profile-data")
      assert {:ok, ^profile} = Vix.Vips.Image.header_value(original, "icc-profile-data")
    end

    test "keeps every frame of an animated WebP it rewrites", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      assert {:ok, media} =
               upload(
                 site,
                 admin,
                 "anim.webp",
                 Pictures.webp(20, 10, :animated, frames: 3, gps: true)
               )

      path = stored(dir, media)
      refute :location in kinds(path)
      {:ok, image} = Image.open(path)
      assert {:ok, 3} = Vix.Vips.Image.header_value(image, "n-pages")
    end
  end

  describe "strip_all" do
    test "stores a file with no metadata at all, turned and in sRGB", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      mode!(site, "strip_all")
      photo = Pictures.jpeg(64, 48, [orientation: 6, icc: :p3] ++ @phone)

      assert {:ok, media} = upload(site, admin, "phone.jpg", photo)
      path = stored(dir, media)

      assert kinds(path) == []
      {:ok, image} = Image.open(path)
      {:ok, names} = Vix.Vips.Image.header_field_names(image)
      refute Enum.any?(names, &(&1 in ["exif-data", "xmp-data", "iptc-data", "icc-profile-data"]))
      assert {Image.width(image), Image.height(image)} == {48, 64}
      assert %{width: 48, height: 64} = media.dimensions

      {:ok, [r, g, b]} = Image.get_pixel(image, 10, 10)
      assert abs(r - 200) <= 6 and abs(g - 120) <= 6 and abs(b - 40) <= 6, "#{inspect([r, g, b])}"
    end
  end

  describe "strip_all, for the text chunks of a PNG" do
    test "stores a PNG without its author's name", %{dir: dir, site: site, admin: admin} do
      mode!(site, "strip_all")
      png = Pictures.png(64, 48, text: [{"Author", "Jane Doe"}])

      assert {:ok, media} = upload(site, admin, "author.png", png)
      path = stored(dir, media)

      refute File.read!(path) =~ "Jane Doe"
      assert kinds(path) == []
      refute path |> Image.open!() |> Image.has_metadata?()
      assert FileSignature.matches?(path, ".png")
    end

    test "under remove_sensitive, keeps the author's name, which is not sensitive", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      png = Pictures.png(64, 48, text: [{"Author", "Jane Doe"}])

      assert {:ok, media} = upload(site, admin, "author.png", png)
      assert File.read!(stored(dir, media)) == png
    end
  end

  describe "keep" do
    test "stores the original bytes", %{dir: dir, site: site, admin: admin} do
      mode!(site, "keep")
      photo = Pictures.jpeg(64, 48, @phone)

      assert {:ok, media} = upload(site, admin, "phone.jpg", photo)
      assert File.read!(stored(dir, media)) == photo
    end
  end

  describe "the notice for the editor" do
    test "says what was removed, and never calls the picture clean", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "phone.jpg", Pictures.jpeg(64, 48, @phone))
      notice = Media.privacy_notice(media)

      assert notice =~ "Removed from this picture before it was stored"
      assert notice =~ "the place it was taken"
      assert notice =~ "the camera's serial numbers"
      assert notice =~ "hidden data"
      refute notice =~ ~r/clean|no personal/i
    end

    test "says nothing for a picture with nothing to remove", %{site: site, admin: admin} do
      assert {:ok, media} =
               upload(site, admin, "clean.jpg", Pictures.jpeg(64, 48, artist: "Jane"))

      assert Media.privacy_notice(media) == nil
    end

    test "under keep, says what the picture still carries", %{site: site, admin: admin} do
      mode!(site, "keep")
      assert {:ok, media} = upload(site, admin, "phone.jpg", Pictures.jpeg(64, 48, @phone))
      assert unmarked(Media.privacy_notice(media)) =~ "still carries the place it was taken"
    end

    test "under strip_all, says all metadata was removed", %{site: site, admin: admin} do
      mode!(site, "strip_all")
      assert {:ok, media} = upload(site, admin, "phone.jpg", Pictures.jpeg(64, 48, @phone))
      assert Media.privacy_notice(media) =~ "All metadata was removed"
    end

    test "is not stored: the row read back has none", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "phone.jpg", Pictures.jpeg(64, 48, @phone))
      read = Ash.get!(Media, media.id, tenant: site.id, authorize?: false)

      assert Media.privacy_notice(read) == nil

      refute read |> Map.from_struct() |> Map.drop([:__metadata__]) |> inspect() =~
               ~r/location|gps/i
    end
  end

  describe "the setting" do
    test "a master sets it for any site, a site admin only for their own", %{site: site} do
      other = create_site!()
      master = create_user_with_permissions!(["admin:dashboard:*"])
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

      assert {:ok, "keep"} = Settings.put_as(master, "media.privacy", "keep", site_id: other.id)
      assert {:ok, "strip_all"} = Settings.put_as(admin, "media.privacy", "strip_all")

      assert {:error, _refused} =
               Settings.put_as(admin, "media.privacy", "keep", site_id: other.id)

      assert Media.privacy(site.id) == "strip_all"
      assert Media.privacy(other.id) == "keep"
    end
  end

  defp kinds_of(bytes) do
    {:ok, findings} = Image.Privacy.scan(bytes)
    findings |> Enum.map(& &1.kind) |> Enum.uniq()
  end
end
