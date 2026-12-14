# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaInspectTest do
  @moduledoc """
  What an upload's one open in the peer (`MishkaCmsCore.Runtime.Media.Inspect`) gives the row:
  the size a browser shows the picture at, read from its header, on every path a picture is
  stored by; and what it refuses.

  `async: false`: the static folder is application config.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Isolated
  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Inspect
  alias MishkaCmsCore.Test.{Files, Pictures}

  @inspected [:mishka_cms, :media, :inspect, :stop]

  setup do
    dir = Path.join(System.tmp_dir!(), "media_inspect_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      File.rm_rf(dir)
    end)

    site = create_site!()
    %{dir: dir, site: site, admin: create_user_with_permissions!(["*"], site_id: site.id)}
  end

  defp staged(name, content) do
    path = Path.join(System.tmp_dir!(), "gervaz_#{System.unique_integer([:positive])}_#{name}")
    File.write!(path, content)
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp upload(site, admin, name, content) do
    Media
    |> Ash.ActionInput.for_action(
      :upload,
      %{file: Ash.Type.File.from_path(staged(name, content)), original_filename: name},
      actor: admin,
      tenant: site.id
    )
    |> Ash.run_action()
  end

  defp form_upload(site, admin, name, content) do
    Media
    |> Ash.Changeset.for_create(
      :form_upload,
      %{media_files: [%{path: staged(name, content), client_name: name}]},
      actor: admin,
      tenant: site.id
    )
    |> Ash.create()
  end

  defp replace(row, admin, name, content) do
    row
    |> Ash.Changeset.for_update(
      :update,
      %{media_files: [%{path: staged(name, content), client_name: name}]},
      actor: admin,
      tenant: row.site_id
    )
    |> Ash.update()
  end

  # The sentence as the editor reads it: a page draws the bidi isolates around each number.
  defp refusal(error), do: error |> Exception.message() |> MishkaCmsCore.Localized.unmark()

  defp on_disk(dir), do: Path.wildcard(Path.join([dir, "**", "*"])) |> Enum.reject(&File.dir?/1)

  describe "dimensions" do
    test "are the size a browser shows, for each kind of picture", %{site: site, admin: admin} do
      for {name, bytes, size} <- [
            {"photo.jpg", Pictures.jpeg(64, 48), {64, 48}},
            {"cover.png", Pictures.png(30, 20), {30, 20}},
            {"anim.gif", Pictures.gif(12, 10, frames: 3), {12, 10}},
            {"lossy.webp", Pictures.webp(40, 30, :lossy), {40, 30}},
            {"lossless.webp", Pictures.webp(41, 31, :lossless), {41, 31}},
            {"extended.webp", Pictures.webp(42, 32, :extended), {42, 32}},
            {"turned.jpg", Pictures.jpeg(64, 48, orientation: 6), {48, 64}}
          ] do
        {width, height} = size
        assert {:ok, media} = upload(site, admin, name, bytes), name

        expected = %{width: width, height: height, unit: "px"}
        expected = if name == "anim.gif", do: Map.put(expected, :frames, 3), else: expected
        assert media.dimensions == expected, name
      end
    end

    test "are measured through the media manager's form, and again on a replace", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} = form_upload(site, admin, "cover.png", Pictures.png(30, 20))
      assert %{width: 30, height: 20} = media.dimensions

      assert {:ok, replaced} = replace(media, admin, "cover.png", Pictures.png(90, 45))
      assert %{width: 90, height: 45} = replaced.dimensions
    end

    test "are left empty for a file that is not a picture, and the peer is not started", %{
      site: site,
      admin: admin
    } do
      ref = :telemetry_test.attach_event_handlers(self(), [@inspected])

      assert {:ok, media} = upload(site, admin, "guide.pdf", Files.pdf())
      assert media.dimensions == %{}
      refute_received {@inspected, ^ref, _measurements, _metadata}

      assert {:ok, _picture} = upload(site, admin, "cover.png", Files.png())
      assert_received {@inspected, ^ref, %{duration: _}, %{outcome: :ok}}
    end

    test "are never an input a request can set", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "cover.png", Files.png())

      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               media
               |> Ash.Changeset.for_update(:update, %{dimensions: %{width: 1, height: 1}},
                 actor: admin,
                 tenant: site.id
               )
               |> Ash.update()

      assert Enum.any?(errors, &match?(%Ash.Error.Invalid.NoSuchInput{input: :dimensions}, &1))

      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               Media
               |> Ash.Changeset.for_create(
                 :create,
                 %{name: "typed", type: :images, size: 1, format: "png", dimensions: %{width: 1}},
                 actor: admin,
                 tenant: site.id,
                 private_arguments: %{stored_path: "/uploads/#{site.id}/media/x/typed.png"}
               )
               |> Ash.create()

      assert Enum.any?(errors, &match?(%Ash.Error.Invalid.NoSuchInput{input: :dimensions}, &1))
    end
  end

  describe "what the file is" do
    test "its type, size and format are read from the file, never an input of an edit, by a site admin or a master",
         %{site: site, admin: admin} do
      master = create_user_with_permissions!(["*"])
      assert {:ok, media} = upload(site, admin, "cover.png", Files.png())

      edits = [
        {:update, [actor: admin, tenant: site.id]},
        {:master_update, [actor: master]}
      ]

      for {action, opts} <- edits,
          input <- [%{type: :videos}, %{size: 1}, %{format: "exe"}] do
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 media |> Ash.Changeset.for_update(action, input, opts) |> Ash.update()

        assert Enum.any?(errors, &match?(%Ash.Error.Invalid.NoSuchInput{}, &1)),
               inspect({action, input})
      end

      assert {:ok, edited} =
               media
               |> Ash.Changeset.for_update(:update, %{name: "renamed"},
                 actor: admin,
                 tenant: site.id
               )
               |> Ash.update()

      assert {edited.type, edited.size, edited.format} == {media.type, media.size, media.format}
    end
  end

  describe "the pixel limit" do
    defp master_upload(master, site, name, content) do
      Media
      |> Ash.ActionInput.for_action(
        :master_upload,
        %{
          file: Ash.Type.File.from_path(staged(name, content)),
          original_filename: name,
          site_id: site.id
        },
        actor: master
      )
      |> Ash.run_action()
    end

    defp with_max_pixels(pixels) do
      Application.put_env(:mishka_cms_core, :media_max_pixels, pixels)
      on_exit(fn -> Application.delete_env(:mishka_cms_core, :media_max_pixels) end)
    end

    test "refuses a few dozen bytes declaring a huge canvas, on every path, and stores nothing",
         %{
           dir: dir,
           site: site,
           admin: admin
         } do
      huge = Pictures.huge_png(60_000, 60_000)
      master = create_user_with_permissions!(["*"])

      for {:error, error} <- [
            upload(site, admin, "huge.png", huge),
            form_upload(site, admin, "huge.png", huge),
            master_upload(master, site, "huge.png", huge)
          ] do
        message = refusal(error)
        assert message =~ "60,000 x 60,000"
        assert message =~ "3,600,000,000"
        assert message =~ "250,000,000"
      end

      assert on_disk(dir) == []
      assert Ash.read!(Media, tenant: site.id, authorize?: false) == []
    end

    test "takes a 100 megapixel panorama at the default", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "pano.png", Pictures.huge_png(12_500, 8_000))
      assert %{width: 12_500, height: 8_000} = media.dimensions
    end

    test "is the configured number, passed into the peer", %{site: site, admin: admin} do
      with_max_pixels(1_000)

      assert {:ok, _media} = upload(site, admin, "small.png", Pictures.png(40, 25))
      assert {:error, error} = upload(site, admin, "big.png", Pictures.png(40, 26))
      assert refusal(error) =~ "40 x 26 pixels (1,040)"
    end

    test "counts every frame of an animation", %{site: site, admin: admin} do
      with_max_pixels(1_000)

      assert {:ok, _media} = upload(site, admin, "one.gif", Pictures.gif(20, 10, frames: 5))
      assert {:error, error} = upload(site, admin, "many.gif", Pictures.gif(20, 10, frames: 6))
      assert refusal(error) =~ "6 frames"
    end
  end

  describe "a file libvips cannot open" do
    test "is refused with a plain error, and nothing is stored", %{
      dir: dir,
      site: site,
      admin: admin
    } do
      broken = Files.png() |> binary_part(0, 24)

      assert {:error, error} = upload(site, admin, "broken.png", broken)
      assert Exception.message(error) =~ "not a picture"
      assert {:error, error} = form_upload(site, admin, "broken.png", broken)
      assert Exception.message(error) =~ "not a picture"

      assert on_disk(dir) == []
      assert Ash.read!(Media, tenant: site.id, authorize?: false) == []
    end
  end

  # libvips decodes AVIF and HEIC through libheif, and which codecs that build carries differs per
  # system: the precompiled libvips `vix` ships has AV1 but no HEVC, a distribution's may have both
  # or neither. Each test asks this machine's libvips (`Inspect.decodes?/1`) and checks the answer
  # an upload gets on it, so the same test is true on a Mac, on CI and in the release image.
  describe "AVIF and HEIC" do
    test "an AVIF is taken on every path, measured and served as image/avif where libvips decodes AV1, and refused in plain words where it does not",
         %{site: site, admin: admin} do
      master = create_user_with_permissions!(["*"])

      if Inspect.decodes?(:avif) do
        assert {:ok, a} = upload(site, admin, "a.avif", Pictures.avif(40, 30))
        assert {:ok, b} = form_upload(site, admin, "b.avif", Pictures.avif(40, 30))
        assert {:ok, c} = master_upload(master, site, "c.avif", Pictures.avif(40, 30))

        for media <- [a, b, c] do
          assert %{width: 40, height: 30} = media.dimensions
          assert media.format == "avif"
          assert String.ends_with?(media.relative_path, ".avif")
        end
      else
        for {fun, name} <- [{&upload/4, "a.avif"}, {&form_upload/4, "b.avif"}] do
          assert {:error, error} = fun.(site, admin, name, Inspect.sample(:avif))
          assert Exception.message(error) =~ "AVIF pictures cannot be read by this site yet"
        end

        assert [] = Ash.read!(Media, tenant: site.id, authorize?: false)
      end

      assert Media.get_content_type("avif") == "image/avif"
    end

    test "a HEIC photo is stored as a JPEG where libvips decodes HEVC, and refused in plain words, with nothing stored, where it does not",
         %{site: site, admin: admin, dir: dir} do
      master = create_user_with_permissions!(["*"])

      paths = [
        {&upload/4, admin, "phone.heic"},
        {&form_upload/4, admin, "phone2.heic"},
        {fn site, master, name, bytes -> master_upload(master, site, name, bytes) end, master,
         "phone3.heif"}
      ]

      for {fun, user, name} <- paths do
        case Inspect.decodes?(:heic) do
          true ->
            assert {:ok, media} = fun.(site, user, name, Pictures.heic()), name
            assert media.format == "jpg"
            assert String.ends_with?(media.relative_path, ".jpg")
            assert %{width: 16, height: 16} = media.dimensions

            assert <<0xFF, 0xD8, 0xFF, _rest::binary>> =
                     File.read!(Path.join(dir, media.relative_path))

          false ->
            assert {:error, error} = fun.(site, user, name, Pictures.heic()), name
            assert Exception.message(error) =~ "HEIC photos cannot be read by this site yet"
        end
      end

      unless Inspect.decodes?(:heic) do
        assert [] = Ash.read!(Media, tenant: site.id, authorize?: false)
        assert on_disk(dir) == []
      end
    end

    test "the peer says which codec it lacks, and never blames the codec for a file it can read" do
      path = staged("phone.heic", Pictures.heic())

      case Inspect.decodes?(:heic) do
        true -> assert {:ok, {:ok, %{converted: ".jpg"}}} = read_in_peer(path, ".heic")
        false -> assert {:ok, {:error, {:no_decoder, :heic}}} = read_in_peer(path, ".heic")
      end

      jpeg = staged("photo.jpg", Pictures.jpeg(20, 10))
      assert {:ok, {:ok, facts}} = read_in_peer(jpeg, ".jpg")
      refute Map.has_key?(facts, :converted)
    end

    test "decodes?/1 answers what this libvips can draw, from a few hundred bytes made for it" do
      for kind <- [:avif, :heic] do
        assert is_boolean(Inspect.decodes?(kind))
        assert byte_size(Inspect.sample(kind)) < 1_024
      end

      assert {:ok, answer} = Isolated.run(Inspect, :decodes?, [:heic], mode: :peer)
      assert answer == Inspect.decodes?(:heic)
    end

    test "a HEIC named .avif is refused by its bytes", %{site: site, admin: admin} do
      assert {:error, error} = upload(site, admin, "phone.avif", Pictures.heic())
      refute Exception.message(error) =~ "HEIC photos"
      assert [] = Ash.read!(Media, tenant: site.id, authorize?: false)
    end
  end

  defp read_in_peer(path, suffix),
    do: Isolated.run(Inspect, :read, [path, [suffix: suffix]], mode: :peer)

  describe "the placeholder and the dominant colour" do
    test "are stored for a picture, and are the new picture's after a replace", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} =
               form_upload(site, admin, "warm.png", Pictures.png(400, 300, color: [200, 120, 40]))

      assert "data:image/webp;base64," <> encoded = media.placeholder
      assert byte_size(media.placeholder) < 2_048
      assert {:ok, <<"RIFF", _size::32, "WEBP", _rest::binary>>} = Base.decode64(encoded)
      assert media.dominant_color =~ ~r/\A#[0-9a-f]{6}\z/
      assert near?(media.dominant_color, [200, 120, 40])

      assert {:ok, replaced} =
               replace(media, admin, "warm.png", Pictures.png(400, 300, color: [20, 60, 200]))

      assert near?(replaced.dominant_color, [20, 60, 200])
      assert replaced.placeholder != media.placeholder
    end

    test "are left empty when the pixels cannot be read, and the upload still stands", %{
      site: site,
      admin: admin
    } do
      assert {:ok, media} = upload(site, admin, "header.png", Pictures.huge_png(400, 300))
      assert %{width: 400, height: 300} = media.dimensions
      assert media.placeholder == nil
      assert media.dominant_color == nil
    end

    test "are never an input a request can set", %{site: site, admin: admin} do
      assert {:ok, media} = upload(site, admin, "cover.png", Files.png())

      for input <- [%{placeholder: "data:image/webp;base64,AAAA"}, %{dominant_color: "#000000"}] do
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 media
                 |> Ash.Changeset.for_update(:update, input, actor: admin, tenant: site.id)
                 |> Ash.update()

        assert Enum.any?(errors, &match?(%Ash.Error.Invalid.NoSuchInput{}, &1))
      end
    end
  end

  defp near?("#" <> hex, rgb) do
    hex
    |> Base.decode16!(case: :lower)
    |> :binary.bin_to_list()
    |> Enum.zip(rgb)
    |> Enum.all?(fn {a, b} -> abs(a - b) <= 8 end)
  end

  describe "Inspect.read/2 in a peer" do
    test "reads a picture with no application started there" do
      path = staged("photo.jpg", Pictures.jpeg(20, 10))

      assert {:ok, {:ok, %{dimensions: %{width: 20, height: 10, unit: "px"}}}} =
               Isolated.run(Inspect, :read, [path, []], mode: :peer)
    end
  end
end
