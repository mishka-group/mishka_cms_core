# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Isolated do
  @moduledoc """
  Runs one function in a separate operating-system process: a peer BEAM started for the call
  (`:peer`, in OTP's `stdlib`) and stopped after it.

  For work done by native code that could take the server down with it: a NIF that crashes on a
  malformed file ends the whole BEAM, and no supervisor can catch that. Run through `run/4`, the
  crash ends the peer, and the caller gets `{:error, reason}` back. Every site keeps serving.

      {:ok, png} = Isolated.run(MyApp.Thumbnail, :draw, [path])
      {:error, _reason} = Isolated.run(:erlang, :halt, [139])

  ## What the peer has

  The caller's code path (`:code.get_path/0`), so every module of the release or the project is
  there to call, with each folder's listing cached so a module loads without a search of every
  folder; no application is started, and no configuration is loaded. `function` starts
  what it needs.

  It is the same Erlang the caller runs: the `erl` of its own ERTS, booted with the `start_clean`
  boot file beside the caller's own — in a release `releases/<version>/start_clean`, with its
  `RELEASE_LIB` — so it starts the same in development and in a release, with nothing on `PATH`.

  ## Options

    * `:timeout` — milliseconds to wait for the answer, default `30_000`; past it the peer is
      killed and the answer is `{:error, :timeout}`
    * `:env` — `[{name, value}]` of charlists for the peer's environment; `false` as the value
      removes a variable the caller has
    * `:nice` — `0..19`, the peer's scheduling priority below the caller's, given to it by the
      system's `nice` (`/usr/bin/nice` or `/bin/nice`); default `0`. Where neither is there, the
      peer runs at the caller's priority
    * `:mode` — `:peer` or `:inline`; only a test build reads it (see "In a test suite"), and
      every other build starts a peer

  ## Answers

  `{:ok, result}` with what `function` returned, else `{:error, reason}`: it raised, it exited, the
  peer died, or it took too long. The caller is never linked to the peer, so nothing it does can
  end the caller.

  ## In a test suite

  A suite that uploads many pictures starts a peer for each one. A test build may run the function
  inline instead: in a monitored process of its own on the caller's node, with the same `:timeout`
  and the same answers, `{:ok, result}`, `{:error, reason}` when it raises, throws or exits, and
  `{:error, :timeout}`.

      # config/test.exs
      config :mishka_cms_core, MishkaCmsCore.Isolated, mode: :inline

  `:mode` given to `run/4`, `:peer` or `:inline`, wins over the config. A test of what only a peer
  does keeps one with `mode: :peer`: a function that ends the BEAM, the peer's `:env` and `:nice`,
  or no application started. Inline, `:env` and `:nice` do not apply, and a function that ends the
  BEAM ends the test run. A caller whose function changes something for the whole
  operating-system process, as `MishkaCmsCore.Runtime.ShareCard` sets its own environment and
  libvips loaders, always passes `mode: :peer`.

  Inline exists only in a test build, decided when this module is compiled: `Mix.env/0` is `:test`,
  or, as a dependency is compiled in `:prod` into its project's build, that build is `_build/test`
  (`Mix.Project.build_path/0`). Any other build has no inline code at all: `:mode` is ignored,
  every call starts a peer, and a configured `mode: :inline` logs one warning when the application
  starts (`warn_ignored_mode/0`).
  """

  require Logger

  @type option ::
          {:timeout, timeout()}
          | {:env, [{charlist(), charlist() | false}]}
          | {:nice, 0..19}
          | {:mode, :peer | :inline}

  @nice_paths ["/usr/bin/nice", "/bin/nice"]
  @test_build? Mix.env() == :test or Path.basename(Mix.Project.build_path()) == "test"

  @spec run(module(), atom(), list(), [option()]) :: {:ok, term()} | {:error, term()}
  def run(module, function, args, opts \\ [])
      when is_atom(module) and is_atom(function) and is_list(args) do
    timeout = Keyword.get(opts, :timeout, 30_000)
    work = opts |> mode(config(), @test_build?) |> work(module, function, args, opts)
    caller = self()
    ref = make_ref()

    {pid, monitor} = spawn_monitor(fn -> send(caller, {ref, work.()}) end)

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        {:ok, result}

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        {:error, reason}
    after
      timeout ->
        Process.exit(pid, :kill)
        Process.demonitor(monitor, [:flush])
        {:error, :timeout}
    end
  end

  if @test_build? do
    defp work(:inline, module, function, args, _opts), do: fn -> apply(module, function, args) end
  end

  defp work(:peer, module, function, args, opts) do
    exec = opts |> Keyword.get(:nice, 0) |> exec()
    env = Keyword.get(opts, :env, [])
    fn -> call(module, function, args, exec, env) end
  end

  @doc """
  Logs one warning when the config asks for `mode: :inline` in a build that is not a test build,
  where it is ignored. Called once when the application starts.
  """
  @spec warn_ignored_mode(keyword(), boolean()) :: :ok
  def warn_ignored_mode(config \\ config(), test_build? \\ @test_build?),
    do: config |> Keyword.get(:mode) |> warn_ignored(test_build?)

  defp warn_ignored(:inline, false) do
    Logger.warning(
      "config :mishka_cms_core, MishkaCmsCore.Isolated, mode: :inline is ignored outside a test build: every call starts a peer"
    )
  end

  defp warn_ignored(_mode, _test_build?), do: :ok

  @doc false
  @spec mode([option()], keyword(), boolean()) :: :peer | :inline
  def mode(opts, config, true = _test_build?) do
    opts
    |> Keyword.get_lazy(:mode, fn -> Keyword.get(config, :mode) end)
    |> inline_or_peer()
  end

  def mode(_opts, _config, false = _test_build?), do: :peer

  defp inline_or_peer(:inline), do: :inline
  defp inline_or_peer(_peer), do: :peer

  defp config, do: Application.get_env(:mishka_cms_core, __MODULE__, [])

  # Linked to the process `run/4` spawned: when that one ends, for any reason, so does the peer.
  defp call(module, function, args, exec, env) do
    {:ok, peer, _node} =
      :peer.start_link(%{
        connection: :standard_io,
        exec: exec,
        args: boot_args(),
        env: env,
        wait_boot: 30_000
      })

    :ok = :peer.call(peer, :code, :add_pathsa, [:code.get_path(), :cache])
    result = :peer.call(peer, module, function, args, :infinity)
    :peer.stop(peer)
    result
  end

  @doc false
  @spec exec(0..19) :: charlist() | {charlist(), [charlist()]}
  def exec(nice) when is_integer(nice) and nice in 1..19 do
    case Enum.find(@nice_paths, &File.exists?/1) do
      nil -> erl()
      path -> {String.to_charlist(path), [~c"-n", Integer.to_charlist(nice), erl()]}
    end
  end

  def exec(_nice), do: erl()

  @doc false
  @spec erl() :: charlist()
  def erl do
    erts = "erts-" <> List.to_string(:erlang.system_info(:version))
    Path.join([List.to_string(:code.root_dir()), erts, "bin", "erl"]) |> String.to_charlist()
  end

  @doc false
  @spec boot_args() :: [charlist()]
  def boot_args do
    vars =
      for {:ok, pairs} <- [:init.get_argument(:boot_var)],
          [name, value] <- pairs,
          arg <- [~c"-boot_var", name, value],
          do: arg

    case :init.get_argument(:boot) do
      {:ok, [[boot]]} -> clean_boot(boot) ++ vars
      _no_boot -> vars
    end
  end

  defp clean_boot(boot) do
    clean = boot |> List.to_string() |> Path.dirname() |> Path.join("start_clean")

    if File.exists?(clean <> ".boot"),
      do: [~c"-boot", String.to_charlist(clean)],
      else: []
  end
end
