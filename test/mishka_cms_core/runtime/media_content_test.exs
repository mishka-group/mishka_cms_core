# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.MediaContentTest do
  @moduledoc """
  A file sent as base64 text, as an agent sends one, through `MishkaCmsCore.Runtime.Media`'s
  `:upload_content` and `:master_upload_content`. Each is an upload: a site admin with the media
  section uploads to their own site, another site's admin and a user without media are refused, a
  master uploads to any site, and a file whose bytes are not what its name says is refused as an
  upload is.

  `async: false` — the static folder is application config.
  """
  use MishkaCmsCore.DataCase, async: false

  alias MishkaCmsCore.Runtime
  alias MishkaCmsCore.Test.Files

  setup do
    dir = Path.join(System.tmp_dir!(), "media_content_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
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
end
