# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Compilers.KeptStylesheetTest do
  @moduledoc """
  A page asked for right after a start links its site's stylesheet. `AssetsState` starts empty and the
  build takes seconds, so the start puts back the CSS of the last complete build. Here a restart is the
  memory emptied and the sites loaded again, with no build after it: the build is held back for good.

  `async: false` — `SiteState` and `AssetsState` are process-global.
  """
  use MishkaCmsCore.ConnCase, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Compilers.{Shared, TailwindCompiler}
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

    assert :ok = TailwindCompiler.restore_kept(site.name)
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
end
