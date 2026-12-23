# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaContentTest do
  @moduledoc """
  A file sent as base64 text or as an https address, as an agent sends one, through
  `MishkaCmsCore.Runtime.Media`'s `:upload_content`, `:upload_from_url` and their master twins.
  Each is an upload: a site admin with the media section uploads to their own site, another site's
  admin and a user without media are refused (and nothing is downloaded for them), a master uploads
  to any site, and a file whose bytes are not what its name says is refused as an upload is. An
  address is served by a local plug through Req's `plug:` and resolved by a test resolver.

  `async: false` — the static folder and `MishkaCmsCore.Runtime.SafeFetch`'s options are
  application config.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Test.Files

  setup do
    dir = Path.join(System.tmp_dir!(), "media_content_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    Application.put_env(:mishka_cms_core, MishkaCmsCore.Runtime.SafeFetch,
      resolver: &resolve/1,
      req_options: [plug: {Req.Test, __MODULE__}]
    )

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      Application.delete_env(:mishka_cms_core, MishkaCmsCore.Runtime.SafeFetch)
      File.rm_rf(dir)
    end)

    site = create_site!()
    other = create_site!()

    %{
      site: site,
      other: other,
      admin: create_user_with_permissions!(["admin:dashboard:runtime:media"], site_id: site.id),
      stranger:
        create_user_with_permissions!(["admin:dashboard:runtime:media"], site_id: other.id),
      page_admin:
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:runtime:media"])
    }
  end

  defp png, do: Base.encode64(Files.png())

  test "a site admin with media uploads a picture to their own site", ctx do
    assert {:ok, media} =
             Runtime.upload_media_content(png(), "dot.png",
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert %{site_id: site_id, type: :images, format: "png"} = media
    assert site_id == ctx.site.id
  end

  test "is refused to another site's admin, a user without media, and a site admin's twin", ctx do
    assert {:error, %Ash.Error.Forbidden{}} =
             Runtime.upload_media_content(png(), "dot.png",
               actor: ctx.stranger,
               tenant: ctx.site.id
             )

    assert {:error, %Ash.Error.Forbidden{}} =
             Runtime.upload_media_content(png(), "dot.png",
               actor: ctx.page_admin,
               tenant: ctx.site.id
             )

    assert {:error, _refused} =
             Runtime.master_upload_media_content(ctx.other.id, png(), "dot.png", actor: ctx.admin)
  end

  test "a master uploads to any site with the twin", ctx do
    assert {:ok, media} =
             Runtime.master_upload_media_content(ctx.other.id, png(), "dot.png",
               actor: ctx.master
             )

    assert media.site_id == ctx.other.id
  end

  test "refuses text that is not base64, and bytes that are not what the name says", ctx do
    assert {:error, %Ash.Error.Invalid{errors: [%{field: :content}]}} =
             Runtime.upload_media_content("not base64 at all!", "dot.png",
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert {:error, _refused} =
             Runtime.upload_media_content(Base.encode64("plain words"), "dot.png",
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  describe ":upload_from_url" do
    setup do
      test_pid = self()

      Req.Test.stub(__MODULE__, fn conn ->
        send(test_pid, {:requested, conn.request_path})

        case conn.request_path do
          "/dot.png" -> served(conn, "image/png", Files.png())
          "/words.png" -> served(conn, "image/png", "plain words")
          "/page.png" -> served(conn, "text/html", Files.html())
          "/planning.m4a" -> served(conn, "audio/x-m4a", Files.m4a())
          "/page.m4a" -> served(conn, "text/html", Files.html())
        end
      end)

      :ok
    end

    test "a site admin with media uploads a picture from an address to their own site", ctx do
      assert {:ok, media} =
               Runtime.upload_media_from_url("https://files.example/dot.png",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert %{site_id: site_id, type: :images, format: "png"} = media
      assert site_id == ctx.site.id
      assert_receive {:requested, "/dot.png"}
    end

    test "takes a recording under the type its server calls it, and no page called one", ctx do
      assert {:ok, %{type: :audio, format: "m4a"}} =
               Runtime.upload_media_from_url("https://files.example/planning.m4a",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :url}]}} =
               Runtime.upload_media_from_url("https://files.example/page.m4a",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end

    test "is refused to another site's admin, a user without media, and a site admin's twin, downloading nothing",
         ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.upload_media_from_url("https://files.example/dot.png",
                 actor: ctx.stranger,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Runtime.upload_media_from_url("https://files.example/dot.png",
                 actor: ctx.page_admin,
                 tenant: ctx.site.id
               )

      assert {:error, _refused} =
               Runtime.master_upload_media_from_url(ctx.other.id, "https://files.example/dot.png",
                 actor: ctx.admin
               )

      refute_received {:requested, _path}
    end

    test "a master uploads from an address to any site with the twin", ctx do
      assert {:ok, media} =
               Runtime.master_upload_media_from_url(
                 ctx.other.id,
                 "https://files.example/dot.png",
                 %{original_filename: "logo.png"},
                 actor: ctx.master
               )

      assert media.site_id == ctx.other.id
    end

    test "refuses a private address, a type the name does not say, and bytes that are not what the name says",
         ctx do
      for url <- [
            "https://inside.example/dot.png",
            "https://169.254.169.254/dot.png",
            "http://files.example/dot.png"
          ] do
        assert {:error, %Ash.Error.Invalid{errors: [%{field: :url}]}} =
                 Runtime.upload_media_from_url(url, actor: ctx.admin, tenant: ctx.site.id)
      end

      refute_received {:requested, _path}

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :url}]}} =
               Runtime.upload_media_from_url("https://files.example/page.png",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, _refused} =
               Runtime.upload_media_from_url("https://files.example/words.png",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :url}]}} =
               Runtime.upload_media_from_url("https://files.example/",
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end
  end

  defp resolve("files.example"), do: {:ok, [{93, 184, 216, 34}]}
  defp resolve("inside.example"), do: {:ok, [{10, 0, 0, 7}]}
  defp resolve(_host), do: {:error, :nxdomain}

  defp served(conn, type, body) do
    conn
    |> Plug.Conn.put_resp_content_type(type, nil)
    |> Plug.Conn.send_resp(200, body)
  end
end
