# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Handlers.BootHandlerTest do
  use ExUnit.Case, async: true
  @moduletag :unit

  import ExUnit.CaptureLog

  alias MishkaCmsCore.Runtime.Handlers.BootHandler

  describe "extension_queues/2 with a queue two extensions declare" do
    setup do
      Application.put_env(:boot_handler_test_ext_d, :oban_queues, mail: 3, twin: 4)

      Application.put_env(:boot_handler_test_ext_e, :oban_queues,
        mail: [limit: 7, paused: true],
        twin: 4
      )

      apps = [:boot_handler_test_ext_e, :boot_handler_test_ext_d]
      on_exit(fn -> for app <- apps, do: Application.delete_env(app, :oban_queues) end)
      %{apps: apps}
    end

    test "has it once, as the larger limit declares it, and says so", %{apps: apps} do
      {config, log} =
        with_log(fn -> BootHandler.extension_queues([queues: [default: 5]], apps) end)

      assert config[:queues] == [mail: [limit: 7, paused: true], twin: 4, default: 5]
      assert log =~ "The Oban queue :mail"
      assert log =~ "boot_handler_test_ext_d 3"
      assert log =~ "boot_handler_test_ext_e [limit: 7, paused: true]"
      refute log =~ ":twin"
    end

    test "is a config Oban starts with", %{apps: apps} do
      {config, _log} = with_log(fn -> BootHandler.extension_queues([queues: []], apps) end)

      assert :ok = Oban.Config.validate(repo: MishkaCmsCore.Repo, queues: config[:queues])
    end

    test "has the host's own entry, whatever they declare, with nothing to say", %{apps: apps} do
      {config, log} = with_log(fn -> BootHandler.extension_queues([queues: [mail: 1]], apps) end)

      assert config[:queues] == [twin: 4, mail: 1]
      refute log =~ ":mail"
    end
  end

  describe "extension_queues/2" do
    setup do
      Application.put_env(:boot_handler_test_ext_a, :oban_queues, ext_a: 10, shared: 3)
      Application.put_env(:boot_handler_test_ext_b, :oban_queues, ext_b: [limit: 2, paused: true])
      Application.put_env(:boot_handler_test_ext_c, :oban_queues, "not a list")

      on_exit(fn ->
        for app <- [:boot_handler_test_ext_a, :boot_handler_test_ext_b, :boot_handler_test_ext_c],
            do: Application.delete_env(app, :oban_queues)
      end)

      %{apps: [:boot_handler_test_ext_b, :boot_handler_test_ext_a, :boot_handler_test_ext_c]}
    end

    test "adds the queues extensions declare, and the host's own entry wins", %{apps: apps} do
      config = BootHandler.extension_queues([queues: [default: 5, shared: 1], repo: :repo], apps)

      assert config[:repo] == :repo
      assert config[:queues][:default] == 5
      assert config[:queues][:shared] == 1
      assert config[:queues][:ext_a] == 10
      assert config[:queues][:ext_b] == [limit: 2, paused: true]
    end

    test "gives a config with no queues the declared ones, and keeps false as it is", %{
      apps: apps
    } do
      assert Keyword.keys(BootHandler.extension_queues([], apps)[:queues]) == [
               :ext_a,
               :shared,
               :ext_b
             ]

      assert BootHandler.extension_queues([queues: false], apps)[:queues] == false
    end

    test "reads every loaded application by default" do
      Application.put_env(:mishka_cms_core, :oban_queues, core_probe: 1)
      on_exit(fn -> Application.delete_env(:mishka_cms_core, :oban_queues) end)

      assert BootHandler.extension_queues(queues: [])[:queues][:core_probe] == 1
    end
  end

  describe "postgres_extensions/2" do
    setup do
      Application.put_env(:boot_handler_test_pg_a, :postgres_extensions, ["vector", __MODULE__])
      Application.put_env(:boot_handler_test_pg_b, :postgres_extensions, ["citext", "pg_trgm"])
      Application.put_env(:boot_handler_test_pg_c, :postgres_extensions, "not a list")

      on_exit(fn ->
        for app <- [:boot_handler_test_pg_a, :boot_handler_test_pg_b, :boot_handler_test_pg_c],
            do: Application.delete_env(app, :postgres_extensions)
      end)

      %{apps: [:boot_handler_test_pg_c, :boot_handler_test_pg_b, :boot_handler_test_pg_a]}
    end

    test "adds what extensions declare after the host's own, each once", %{apps: apps} do
      assert BootHandler.postgres_extensions(["ash-functions", "citext"], apps) == [
               "ash-functions",
               "citext",
               "vector",
               __MODULE__,
               "pg_trgm"
             ]
    end

    test "keeps the host's list when no extension declares one" do
      assert BootHandler.postgres_extensions(["ash-functions"], [:boot_handler_test_pg_none]) ==
               ["ash-functions"]
    end
  end

  describe "asset_job/3 — unique + debounced per-site build job" do
    test "targets the :assets queue with the runtime compiler worker" do
      job = BootHandler.asset_job("site_a", "site-a-id", "css")

      assert Ecto.Changeset.get_change(job, :queue) == "assets"

      assert Ecto.Changeset.get_change(job, :worker) ==
               "MishkaCmsCore.Runtime.Workers.RuntimeCompilerWorker"
    end

    test "carries the site name and asset type in args" do
      args =
        "site_a" |> BootHandler.asset_job("site-a-id", "css") |> Ecto.Changeset.get_change(:args)

      assert args.resource == "MishkaCmsCore.Runtime.Handlers.BootHandler"
      assert args.action == "boot_handler"
      assert args.data == %{site_name: "site_a", site_id: "site-a-id", type: "css"}
    end

    test "is configured unique over {worker, args} for available + scheduled" do
      unique =
        "site_a"
        |> BootHandler.asset_job("site-a-id", "css")
        |> Ecto.Changeset.get_change(:unique)

      assert unique.fields == [:worker, :args]
      assert unique.states == [:available, :scheduled]
    end

    test "is debounced (scheduled in the future) and replaces scheduled_at on conflict" do
      job = BootHandler.asset_job("site_a", "site-a-id", "css")

      assert DateTime.compare(Ecto.Changeset.get_change(job, :scheduled_at), DateTime.utc_now()) ==
               :gt

      assert Ecto.Changeset.get_change(job, :replace) == [scheduled: [:scheduled_at]]
    end

    test "same {site, type} produces unique-equal args (coalesces); different type does not" do
      a1 =
        "site_a" |> BootHandler.asset_job("site-a-id", "css") |> Ecto.Changeset.get_change(:args)

      a2 =
        "site_a" |> BootHandler.asset_job("site-a-id", "css") |> Ecto.Changeset.get_change(:args)

      b = "site_a" |> BootHandler.asset_job("site-a-id", "js") |> Ecto.Changeset.get_change(:args)

      c =
        "site_b" |> BootHandler.asset_job("site-b-id", "css") |> Ecto.Changeset.get_change(:args)

      assert a1 == a2
      refute a1 == b
      refute a1 == c
    end
  end

  describe "classify_compile_stream_result/1 — on_timeout: :kill_task keeps boot alive" do
    test "a clean item reports nothing" do
      assert BootHandler.classify_compile_stream_result({:ok, nil}) == nil
    end

    test "a broken-but-skipped item passes its error tuple through" do
      assert BootHandler.classify_compile_stream_result({:ok, {:error, :not_found}}) ==
               {:error, :not_found}
    end

    test "a timed-out item becomes a compilation_exit (not a crash that aborts boot)" do
      assert BootHandler.classify_compile_stream_result({:exit, :timeout}) ==
               {:compilation_exit, :timeout}
    end

    test "any exit reason is carried through the same way" do
      assert BootHandler.classify_compile_stream_result({:exit, {:shutdown, 1}}) ==
               {:compilation_exit, {:shutdown, 1}}
    end
  end

  describe "build_error_template_content/1 — what the site's stylesheet scans" do
    @error_pages [
      %{
        status: 404,
        template: ~s(<p class="status-class">gone</p>),
        layout: %{"template" => ~s(<div class="layout-class"><%= @inner_content %></div>)}
      }
    ]

    test "a record read at boot carries every status's layout" do
      record =
        struct(MishkaCmsCore.Runtime.ErrorPage,
          root_layout_template: ~s(<body class="root-class"><%= @inner_content %></body>),
          helpers: [],
          error_pages: @error_pages
        )

      content = BootHandler.build_error_template_content(record)

      assert content =~ "root-class"
      assert content =~ "status-class"
      assert content =~ "layout-class"
    end

    test "the default entry's template and layout are carried like a code's" do
      record =
        struct(MishkaCmsCore.Runtime.ErrorPage,
          helpers: [],
          error_pages: [
            %{
              status: :default,
              template: ~s(<p class="default-class">oops</p>),
              layout: %{"template" => ~s(<div class="default-layout">{@inner_content}</div>)}
            }
          ]
        )

      content = BootHandler.build_error_template_content(record)

      assert content =~ "default-class"
      assert content =~ "default-layout"
    end

    test "a job's data carries them the same way" do
      data = %{
        "root_layout_template" => ~s(<body class="root-class"><%= @inner_content %></body>),
        "helpers" => [],
        "error_pages" => [
          %{
            "status" => 404,
            "template" => ~s(<p class="status-class">gone</p>),
            "layout" => %{"template" => ~s(<div class="layout-class"><%= @inner_content %></div>)}
          }
        ]
      }

      content = BootHandler.build_error_template_content(data)

      assert content =~ "status-class"
      assert content =~ "layout-class"
    end
  end
end
