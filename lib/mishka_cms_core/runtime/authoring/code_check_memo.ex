# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.CodeCheckMemo do
  @moduledoc """
  Remembers which modules `MishkaCmsCore.Runtime.Authoring.CodeCheck` has already compiled without
  a fault, so the same code is not compiled again while nothing it depends on has changed.

  ## Why

  A check compiles the whole page (about 25 ms warm), and the same code is checked again and again:
  a form validates at each change, including a change to the title, then the submit checks the same
  code once more; a site's provisioning writes the same sample pages to every new site; a seed or a
  test fixture writes one template many times. Measured on the core suite, `page_test.exs` checked
  124 pages that held 13 different codes.

  ## What a remembered answer stands on

  A compile's outcome is a function of three things, and an entry holds all three:

    * **The module it compiles**, as the AST `CodeCheck` hands to `Code.compile_quoted/2`, after
      every compiler stage has run, with the rehearsal module's own name taken out. The stages run
      on every check, so a change to a stage, to the HEEx engine or to the settings the engine reads
      while it builds the template is a change to this AST.
    * **How the node compiles**: `Code.compiler_options/0`, the Elixir version and the
      `:phoenix_live_view` and HEEx settings the engine may read while the module expands.
    * **Every module the compile consulted**, as Elixir's own lexical tracker records them: the
      modules whose macros it expanded (`use`, the HEEx engine), the ones it imported or required,
      the structs it built and every remote call it compiled. This is the list Mix reads to decide
      whether a module must be compiled again. Each one is kept with the MD5 of its loaded code, or
      as absent. A component kit compiled at runtime, a host's `CoreComponents` reloaded in dev, an
      extension installed or removed: any of them changes an MD5 or a presence on that list.

  `recall/2` answers `:hit` only when the AST, the options and every recorded module are what they
  were. Anything else is a miss, and the check compiles as it always did. Only a compile that
  succeeded is remembered: a refusal is compiled each time, so its message is always fresh and in
  the author's own locale.

  Two things are not on the list. A module the compile never names, that a macro only calls while
  it expands (a library's own internals), and mutable state such a macro reads other than the
  settings named above (another library's `Application.get_env/2`, a file, the database). Both are
  library code and configuration: they change with a deploy, which restarts the node and starts
  this table empty, not while it serves. No macro a runtime module expands reads such state today.

  ## How the list is taken

  `watched/1` adds `@after_compile #{inspect(__MODULE__)}` to the module before it is compiled. That
  callback runs in the compiling process right after the module is built, while its lexical tracker
  is still alive, and leaves what the tracker recorded in the process dictionary for `keep/2`. When
  the tracker answers in a shape this module does not know (a future Elixir), nothing is kept, and
  every check compiles.

  ## Size

  The table holds at most 1,000 entries; reaching it empties the table, which costs only the
  compiles that rebuild it. An entry is a hash and a list of about forty module names.

  ## Telemetry

    * `[:mishka_cms, :runtime, :code_recalled]` — a check asked for a remembered answer before
      compiling. Measurements: none. Metadata: `:kind` (`:page` or `:error_page`) and `:result`:
      `:hit` (nothing was compiled), `:miss` (compiled) or `:off` (no table, as in a host that has
      not started the core application).
  """

  use GenServer

  @table :mishka_cms_code_check_memo
  @limit 1_000
  @references {__MODULE__, :references}
  @recalled [:mishka_cms, :runtime, :code_recalled]

  # What the rehearsal module's own name becomes in the key, so two checks of the same code under
  # different names (`CodeCheck.C1`, `CodeCheck.C2`) share one entry.
  @placeholder Module.concat(__MODULE__, "Rehearsal")

  @typedoc "What a check is remembered under, or `nil` when nothing is remembered on this node."
  @type key :: binary() | nil

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [
      :named_table,
      :set,
      :public,
      read_concurrency: true,
      write_concurrency: true
    ])

    {:ok, nil}
  end

  @doc """
  The key the module `ast` is remembered under: a SHA-256 of the AST with `module`, the rehearsal
  name it is compiled under, replaced, and of how the node compiles. `nil` when the table is not
  there.
  """
  @spec key(Macro.t(), module()) :: key()
  def key(ast, module) do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      _table ->
        normalized = Macro.prewalk(ast, &unname(&1, module))
        compiling = {Code.compiler_options(), System.version(), engine_settings()}

        :crypto.hash(:sha256, :erlang.term_to_binary({normalized, compiling}, [:deterministic]))
    end
  end

  defp unname(module, module), do: @placeholder
  defp unname(node, _module), do: node

  # What the HEEx engine and LiveView's colocated assets read from the application environment.
  defp engine_settings do
    {Application.get_all_env(:phoenix_live_view),
     Application.get_env(:phoenix, :trim_on_html_eex_engine)}
  end

  @doc """
  Whether the module under `key` compiled before, and every module that compile consulted is still
  the same code. Announces the answer as `[:mishka_cms, :runtime, :code_recalled]` with `kind`.
  """
  @spec recall(key(), :page | :error_page) :: :hit | :miss | :off
  def recall(key, kind) do
    result = lookup(key)
    :telemetry.execute(@recalled, %{}, %{kind: kind, result: result})
    result
  end

  defp lookup(nil), do: :off

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, consulted}] -> if Enum.all?(consulted, &unchanged?/1), do: :hit, else: :miss
      [] -> :miss
    end
  end

  defp unchanged?({module, identity}), do: identity(module) == identity

  # The MD5 of the code loaded for `module`, loading it as the compile would, or `:absent`.
  defp identity(module) do
    case Code.ensure_loaded(module) do
      {:module, ^module} -> module.module_info(:md5)
      {:error, _reason} -> :absent
    end
  end

  @doc """
  `ast` with the callback that records what its compile consults, for `keep/2` to read once the
  compile succeeded. Anything but one `defmodule` is returned as it is, so nothing is recorded and
  nothing is kept.
  """
  @spec watched(Macro.t()) :: Macro.t()
  def watched({:defmodule, meta, [name, [do: body]]}) do
    hook = quote do: @after_compile(unquote(__MODULE__))
    {:defmodule, meta, [name, [do: {:__block__, [], [hook, body]}]]}
  end

  def watched(ast), do: ast

  @doc false
  # Runs in the compiling process, after the module is built and before its tracker stops.
  def __after_compile__(env, _bytecode) do
    Process.put(@references, references(env.lexical_tracker))
  end

  defp references(tracker) when is_pid(tracker) do
    if function_exported?(Kernel.LexicalTracker, :references, 1) do
      case Kernel.LexicalTracker.references(tracker) do
        # Kept only when no `Application.compile_env/3` was read while expanding: its value is not
        # on the list.
        {compile, exports, runtime, []}
        when is_list(compile) and is_list(exports) and is_list(runtime) ->
          Enum.uniq(compile ++ exports ++ runtime)

        _unknown_shape ->
          nil
      end
    end
  end

  defp references(_no_tracker), do: nil

  @doc """
  Remembers that the module under `key`, compiled as `module`, compiled without a fault, with what
  `watched/1` recorded of its compile. Does nothing when there is no key or nothing was recorded.
  """
  @spec keep(key(), module()) :: :ok
  def keep(key, module) do
    case {key, Process.delete(@references)} do
      {key, modules} when is_binary(key) and is_list(modules) ->
        consulted =
          for consulted <- modules, consulted != module, do: {consulted, identity(consulted)}

        bound()
        :ets.insert(@table, {key, consulted})
        :ok

      _nothing_to_keep ->
        :ok
    end
  end

  @doc "Forgets what `watched/1` recorded in this process, before a compile that may not finish."
  @spec reset() :: :ok
  def reset do
    Process.delete(@references)
    :ok
  end

  defp bound do
    if :ets.info(@table, :size) >= @limit, do: :ets.delete_all_objects(@table)
  end
end
