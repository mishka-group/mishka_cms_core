# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media.CacheControlTest do
  use MishkaCmsCore.DataCase, async: false

  import Plug.Conn

  alias MishkaCmsCore.Runtime.Media.CacheControl
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @key CacheControl.setting_key()

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()
    a = create_site!()
    b = create_site!()

    %{
      a: a,
      b: b,
      master: create_user_with_permissions!(["*"]),
      admin: create_user_with_permissions!(["admin:dashboard:setting"], site_id: a.id)
    }
  end

  test "a site keeps its files 300 seconds until anyone sets another time", %{a: a} do
    assert CacheControl.seconds(a.id) == 300
    assert CacheControl.header(a.id) == "public, max-age=300"
    assert %{scope: :both, category: "media", default: 300} = Settings.definition(@key)
  end

  test "a master's Global time holds for every site that sets none", ctx do
    assert {:ok, 3600} = Settings.put_as(ctx.master, @key, 3600)
    assert CacheControl.header(ctx.a.id) == "public, max-age=3600"
    assert CacheControl.header(ctx.b.id) == "public, max-age=3600"
  end

  test "a site's own time replaces the Global one for that site alone, 0 checks every time",
       ctx do
    {:ok, _} = Settings.put_as(ctx.master, @key, 3600)
    assert {:ok, 60} = Settings.put_as(ctx.admin, @key, 60)
    assert CacheControl.header(ctx.a.id) == "public, max-age=60"
    assert CacheControl.header(ctx.b.id) == "public, max-age=3600"

    assert {:ok, 0} = Settings.put_as(ctx.master, @key, 0, site_id: ctx.b.id)
    assert CacheControl.header(ctx.b.id) == "public, no-cache"
  end

  test "a site's admin cannot set another site's time", ctx do
    assert {:error, _refused} = Settings.put_as(ctx.admin, @key, 5, site_id: ctx.b.id)
    assert CacheControl.seconds(ctx.b.id) == 300
  end

  test "the field takes whole seconds from 0 to one year" do
    definition = Settings.definition(@key)
    assert {:ok, 600} = Settings.cast(definition, "600")
    assert {:ok, 0} = Settings.cast(definition, "-5")
    assert {:ok, 31_536_000} = Settings.cast(definition, "99999999999")
    assert :error = Settings.cast(definition, "1.5")
    assert :error = Settings.cast(definition, "soon")
  end

  describe "the plug before the uploads Plug.Static" do
    test "sends an open site's file with the site's time, and its 304 too", %{a: a} do
      {:ok, _} = Settings.put(@key, 120, site_id: a.id)

      for status <- [200, 206, 304] do
        sent = a.id |> path("media/2026/logo.png") |> served(status)
        assert get_resp_header(sent, "cache-control") == ["public, max-age=120"]
      end

      sent = a.id |> path("variants/x/thumb.webp") |> served(200, :head)
      assert get_resp_header(sent, "cache-control") == ["public, max-age=120"]
    end

    test "leaves share cards, icons, refusals, other methods and closed sites alone", %{a: a} do
      immutable = "public, max-age=31536000, immutable"

      for folder <- ["share", "icons", "%73hare"] do
        sent = a.id |> path("#{folder}/card.jpg") |> served(200, :get, immutable)
        assert get_resp_header(sent, "cache-control") == [immutable]
      end

      refute a.id |> path("media/gone.png") |> served(404) |> public?()
      refute a.id |> path("media/logo.png") |> served(200, :post) |> public?()
      refute "not-a-site" |> path("media/x.png") |> served(200) |> public?()

      {:ok, _} = Settings.put("cms.offline", true, site_id: a.id)
      refute a.id |> path("media/logo.png") |> served(200) |> public?()
    end
  end

  # Plug.Conn sends `max-age=0, private, must-revalidate` when nothing set a header.
  defp public?(sent), do: Enum.any?(get_resp_header(sent, "cache-control"), &(&1 =~ "public"))

  defp path(site, file), do: "/uploads/#{site}/#{file}"

  defp served(path, status, method \\ :get, header \\ nil) do
    conn = Plug.Test.conn(method, path) |> CacheControl.call(CacheControl.init([]))
    conn = if header, do: put_resp_header(conn, "cache-control", header), else: conn
    send_resp(conn, status, "")
  end
end
