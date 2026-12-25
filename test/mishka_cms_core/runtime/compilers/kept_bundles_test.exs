# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Compilers.KeptBundlesTest do
  @moduledoc """
  A page asked for right after a start links its site's stylesheet and script. `AssetsState` starts empty
  and the builds take seconds, so the start puts back those of the last complete build. Here a restart is
  the memory emptied and the sites loaded again, with no build after it: both builds are held back until
  a test runs one.

  `async: false` — `SiteState` and `AssetsState` are process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Compilers.{
    JavaScriptCompiler,
    KeptBundles,
    Shared,
    TailwindCompiler
  }

  alias MishkaCmsCore.Runtime.Compilers.Helpers, as: Builds
  alias MishkaCmsCore.Runtime.Handlers.{BootHandler, SiteRuntime}
  alias MishkaCmsCore.Runtime.Helpers
  alias MishkaCmsCore.Runtime.States.{AssetsState, SiteState}

  @moduletag :integration

  setup do
    TailwindCompiler.ensure_installed()
    host = "kept-#{System.unique_integer([:positive])}.test"
    site = create_site!(name: host, host: host, active: true)

    BootHandler.create_template_file(site.name, "page", "home", ~s(<p class="gap-[31px]">Hi</p>))

    on_exit(fn ->
      SiteState.delete(site.id)
      SiteRuntime.purge_parts(site.name, [], true)
    end)

    %{site: site, folder: Helpers.static_temp_dir(["runtime", site.name])}
  end

  defp restart(site) do
    SiteState.delete(site.id)
    AssetsState.delete_by_site(site.name)
    assert Shared.site_css_href(site.name) == nil
    assert Shared.site_js_href(site.name) == nil
    assert :ok = BootHandler.load_sites()
  end

  # What the host's `RuntimeLive` listens on for an open page: it hands the address on to the browser,
  # which links it, or swaps it for the one the page has.
  defp open_page(site),
    do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "site:#{site.name}:assets")

  defp ask(site, path) do
    build_conn()
    |> Map.put(:host, site.host)
    |> Map.update!(:req_headers, &[{"host", site.host} | &1])
    |> put_req_header("accept-encoding", "gzip")
    |> get(path)
  end

  defp decoded(conn) do
    assert ["gzip"] = get_resp_header(conn, "content-encoding")
    conn |> response(200) |> :zlib.gunzip()
  end

  test "the link is there before the build, at the address it had, and answers 200", %{site: site} do
    {:ok, css} = TailwindCompiler.compile_and_store(site.name)
    assert css =~ "31px"
    href = Shared.site_css_href(site.name)

    restart(site)

    assert Shared.site_css_href(site.name) == href
    conn = ask(site, href)
    assert response(conn, 200) == css
    assert get_resp_header(conn, "content-encoding") == []
  end

  test "on a new disk a page drawn before the build hears of the stylesheet once it is built", %{
    site: site
  } do
    # A new container: nothing in memory, nothing kept, and the build still to come.
    restart(site)
    assert Shared.site_css_href(site.name) == nil
    open_page(site)

    {:ok, css} = TailwindCompiler.compile_and_store(site.name)

    assert_received {:css_updated, hash}
    assert site |> ask("/assets/css/#{site.name}/#{hash}.css") |> decoded() == css
  end

  test "a kept stylesheet older than the templates is replaced on the open pages by the build", %{
    site: site
  } do
    {:ok, _css} = TailwindCompiler.compile_and_store(site.name)
    old = AssetsState.hash(site.name, "css")
    BootHandler.create_template_file(site.name, "page", "home", ~s(<p class="gap-[33px]">Hi</p>))
    restart(site)
    assert AssetsState.hash(site.name, "css") == old
    open_page(site)

    {:ok, css} = TailwindCompiler.compile_and_store(site.name)

    assert_received {:css_updated, hash} when hash != old
    assert css =~ "33px"
    assert site |> ask(Shared.site_css_href(site.name)) |> decoded() == css

    restart(site)
    assert AssetsState.hash(site.name, "css") == hash
  end

  test "a build that changes nothing after a start is told to no open page", %{site: site} do
    {:ok, _css} = TailwindCompiler.compile_and_store(site.name)
    restart(site)
    open_page(site)

    {:ok, _same} = TailwindCompiler.compile_and_store(site.name)

    refute_received {:css_updated, _hash}
    assert AssetsState.exists?(site.name, "brotli_css")
  end

  test "a site that never built has no link, and one that has a stylesheet keeps it", %{
    site: site
  } do
    restart(site)
    assert Shared.site_css_href(site.name) == nil

    {:ok, _css} = TailwindCompiler.compile_and_store(site.name)

    AssetsState.save(%{
      id: site.name,
      type: "css",
      value: "p{}",
      hash: "newer",
      updated_at: DateTime.utc_now()
    })

    assert :ok = KeptBundles.restore([site.name])
    assert AssetsState.hash(site.name, "css") == "newer"
  end

  test "it leaves with the site, and a folder that cannot be written costs the build nothing", %{
    site: site,
    folder: folder
  } do
    {:ok, _css} = TailwindCompiler.compile_and_store(site.name)
    kept = Path.join(folder, "last_built_css")
    assert File.regular?(kept)
    assert ["last_built_css", "page"] = folder |> File.ls!() |> Enum.sort()

    File.rm!(kept)
    File.mkdir_p!(Path.join(kept, "in_the_way"))
    {built, log} = with_log(fn -> TailwindCompiler.compile_and_store(site.name) end)
    assert {:ok, _css} = built
    assert log =~ "is not kept for the next start"
    assert ["last_built_css", "page"] = folder |> File.ls!() |> Enum.sort()

    SiteRuntime.purge_parts(site.name, [], true)
    refute File.exists?(folder)
  end

  describe "the script" do
    setup %{site: site} do
      js = Helpers.static_temp_dir(["js_assets", "js"])
      File.mkdir_p!(js)

      File.write!(
        Path.join(js, "boot.js"),
        "export function boot(hooks) { window.hooks = hooks }\n"
      )

      File.write!(Path.join(js, "shared_hooks.js"), "export default {}\n")
      File.write!(Path.join(js, "site_hooks.js"), "export default {}\n")

      MishkaCmsCore.Runtime.JsHook
      |> Ash.Changeset.for_create(
        :master_create,
        %{
          name: "chart",
          content: ~s|export default { mounted() { window.__chart = "DRAWN_LATER"; } };|,
          lazy: true,
          site_id: site.id
        },
        authorize?: false
      )
      |> Ash.create!(authorize?: false)

      :ok
    end

    test "is there before the build, at the address it had, with the hooks it loads later", %{
      site: site
    } do
      {:ok, js} = JavaScriptCompiler.compile_and_store(site.name)
      href = Shared.site_js_href(site.name)
      assert [module] = lazy_modules(site)

      restart(site)

      assert Shared.site_js_href(site.name) == href
      assert site |> ask(href) |> response(200) == js
      assert site |> ask(module) |> response(200) =~ "DRAWN_LATER"

      open_page(site)
      {:ok, ^js} = JavaScriptCompiler.compile_and_store(site.name)
      refute_received {:js_updated, _hash}
      assert site |> ask(href) |> decoded() == js
    end

    test "of the shared base comes back for every site that has it, and not for the base", %{
      site: site
    } do
      :ok = KeptBundles.keep_js(site.name, :shared)
      other = create_site!(name: "also-" <> site.name, host: "also-" <> site.host, active: true)
      :ok = KeptBundles.keep_js(other.name, :shared)
      base = Helpers.static_temp_dir(["runtime", "__shared_base__"])
      AssetsState.delete_by_site("__shared_base__")

      on_exit(fn ->
        File.rm_rf!(base)
        SiteState.delete(other.id)
        SiteRuntime.purge_parts(other.name, [], true)
      end)

      :ok = KeptBundles.keep_js("__shared_base__", "base()", %{})
      restart(site)

      assert AssetsState.get_value(site.name, "js") == "base()"
      assert AssetsState.get_value(other.name, "js") == "base()"
      refute AssetsState.exists?("__shared_base__", "js")
    end

    test "of another version of LiveView, or one cut short, is not put back", %{
      site: site,
      folder: folder
    } do
      :ok = KeptBundles.keep_js(site.name, "old()", %{})
      file = Path.join(folder, "last_built_js")
      kept = file |> File.read!() |> JSON.decode!()

      for content <- [JSON.encode!(%{kept | "live_view" => "0.0.1"}), ~s({"js": "ol)] do
        File.write!(file, content)
        restart(site)
        assert Shared.site_js_href(site.name) == nil
      end
    end
  end

  describe "a page drawn with neither, whose script is asked for at current.js" do
    setup %{site: site} do
      restart(site)
      test = self()
      handler = "waiting-#{site.name}"

      :telemetry.attach(
        handler,
        [:mishka_cms, :assets, :waiting],
        fn _event, _count, meta, _config -> send(test, {:waiting, meta.site}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)
      %{current: "/assets/js/#{site.name}/current.js"}
    end

    test "is held until the script is built, and then sent on to it", %{
      site: site,
      current: current
    } do
      asked = Task.async(fn -> ask(site, current) end)
      name = site.name
      assert_receive {:waiting, ^name}

      put_script(site, "built()")

      conn = Task.await(asked)
      assert redirected_to(conn) == Shared.site_js_href(site.name)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "is sent on at once when there is a script, with the preview link it was asked with", %{
      site: site,
      current: current
    } do
      put_script(site, "built()")

      assert site |> ask(current <> "?preview=a-token") |> redirected_to() ==
               Shared.site_js_href(site.name) <> "?preview=a-token"

      refute_received {:waiting, _site}
    end

    test "is answered with a script that asks again when the build takes longer", %{
      site: site,
      current: current
    } do
      Application.put_env(:mishka_cms_core, :bundle_wait, 0)
      on_exit(fn -> Application.delete_env(:mishka_cms_core, :bundle_wait) end)

      conn = ask(site, current)

      assert response(conn, 200) =~ "document.currentScript.src"
      assert response_content_type(conn, :js) =~ "javascript"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "is refused at once when the script does not build, and for another site", %{
      site: site,
      current: current
    } do
      assert site |> ask("/assets/js/another-site/current.js") |> response(404)

      Builds.record_asset_build(site.name, "js", {:error, "it does not build", :nothing})
      on_exit(fn -> Builds.forget_asset_builds(site.name) end)

      assert site |> ask(current) |> response(404)
      refute_received {:waiting, _site}
    end
  end

  # As a build ends: stored, then told.
  defp put_script(site, js) do
    AssetsState.save(%{
      id: site.name,
      type: "js",
      value: js,
      hash: "built",
      updated_at: DateTime.utc_now()
    })

    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      "site:#{site.name}:assets",
      {:js_updated, "built"}
    )
  end

  defp lazy_modules(site) do
    for "lazy_js:" <> hash <- AssetsState.types(site.name),
        do: "/assets/js/#{site.name}/#{hash}.js"
  end
end
