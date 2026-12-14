# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.CodeCheck do
  @moduledoc """
  Compiles a page's code, or an Error Page's, without loading it, so an author is told about a
  mistake instead of a visitor being shown one.

  ## Why this has to exist

  A page's `template`, `events`, `infos` and `helpers` are all Elixir by the time
  `MishkaCmsCore.Runtime.Compilers.LiveViewCompiler` is done with them, and nothing between the form
  and the BEAM reads them first. The failure that follows is quiet in three different ways:

    * a page whose `precompile` is false — the default — is not compiled when it is saved, so the
      save reports success and `MishkaCmsCore.Runtime.RuntimeStatus` reports `Ready`;
    * a page whose module IS loaded and then fails to recompile keeps serving the previous version,
      because the old code is only purged on the success branch;
    * the reason is recorded in `MishkaCmsCore.Runtime.States.CompileFailureState` and read by
      nothing that a human can see.

  So the author saves, is told nothing, and the page either does not change or 500s for the first
  visitor. This module is the missing answer to "did that work?".

  ## Three classes of wrong, and which of them a check can catch

  Measured against the real compiler:

      {:noreply, socket}     parses, compiles, works
      {:noreply, socket      raises TokenMissingError — caught here, with a line
      def def def            parses fine, fails when the module is compiled — caught here
      ""                     parses to nothing, compiles to nil, crashes on the first click —
                             caught here by name, because the message a reader needs is not the
                             one the runtime would eventually give them

  ## Telemetry

    * `[:mishka_cms, :runtime, :code_checked]` — one check has finished. Measurements: none.
      Metadata: `:kind` (`:page`, `:error_page` or `:template`) and `:outcome` (`:ok` or `:error`).
      A test waits on it, and it shows the compile cost an operator pays per write.
    * `[:mishka_cms, :runtime, :code_recalled]` — before each module compile, whether the same
      module already compiled and nothing it consulted has changed (`:result` is `:hit`, and
      nothing is compiled), or not (`:miss`). See `MishkaCmsCore.Runtime.Authoring.CodeCheckMemo`.

  ## The same code is compiled once

  A form checks at each change and again on submit, and a seed or a new site's provisioning writes
  the same pages many times. A module that compiled without a fault is remembered with every module
  its compile consulted, and while all of them are the same code the check answers `:ok` without
  compiling: `MishkaCmsCore.Runtime.Authoring.CodeCheckMemo`. The stages still run on every check,
  so a fault in a fragment or in the template is found as before, and a refusal is never
  remembered.

  ## The budget

  Compiling a page means expanding `use MishkaCmsWeb, :live_view`, which is about a second of work,
  so the budget is generous: it is here to catch a macro that never returns, not to police a busy
  machine. Checks do not wait for each other — each compiles under a name no other holds — so the
  deadline only ever covers one compile.

  ## The code checked is a candidate, signed for the check only

  What is handed to `check/2` is what an author is about to write, and it is signed the way the
  write will sign it (`MishkaCmsCore.Runtime.Resources.Changes.SignCode`), by
  `MishkaCmsCore.Runtime.Authoring.CodeSignature.put_new/2`: code new to the row is signed, and code
  the row already stores keeps that stored copy's trust. The row comes as the `:stored` option, the
  record being edited; without it every entry is new, as on a create. A copy of another row passes
  that row's code fields as `:source` instead, and each entry carries the trust of the source entry
  at its position (`CodeSignature.carry/2`). So the check compiles the code
  that will run after the save. Unsigned, every handler, info, state value and helper would compile
  to the compiler's inert clause: the check would miss an undefined function in them, and the trust
  gate would log a "not signed for this deployment" warning for code nobody tampered with. An entry
  the row stores unsigned is checked inert, with that warning, as it will run.

  The signature lives only in the check's own copy of the entries, which is compiled into a module
  that is never called and is purged afterwards. Nothing is stored and the compiler is unchanged, so
  stored code that carries no valid signature is still compiled inert, with the warning, at runtime
  and at boot. With no signing key configured, nothing is signed.

  ## Fidelity

  The stages are `LiveViewCompiler`'s own — `build_assigns/1`, `build_page_forms/1`,
  `build_event_handlers/1`, `build_info_handlers/1`, `build_renders/1`, `build_helpers/1`,
  `create_module_ast/1` — called directly rather than through `build_module/1`, which differs only
  in firing the `runtime:compile:before_page` hook and a telemetry span. A check must not fire either, and a check
  that reimplemented the stages would eventually pass code the real compile rejects.

  Running them one at a time is also what makes the error attributable: each stage owns one group of
  fragments, so a raise identifies the tab without parsing the message.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Authoring.CodeCheckMemo
  alias MishkaCmsCore.Runtime.Authoring.CodeSignature
  alias MishkaCmsCore.Runtime.Authoring.Containment
  alias MishkaCmsCore.Runtime.Authoring.HtmlTokenizer
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node
  alias MishkaCmsCore.Runtime.Compilers.ErrorCompiler
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Runtime.ErrorStatus

  # GENEROUS ON PURPOSE. Compiling a page means expanding `use MishkaCmsWeb, :live_view`, which is
  # about a second of work on a warm machine and more on a cold or busy one. The budget is here to
  # catch a macro that never returns, not to police a slow box, and a check that spuriously reports
  # "this took too long" is worse than no budget at all.
  @compile_budget 30_000

  # Named the way the runtime's own compilers name theirs, so `trim_file/1` strips it from a message
  # by the same rule.
  @template_file "mishka_cms_runtime_template_check"

  @checked [:mishka_cms, :runtime, :code_checked]

  @typedoc """
  One thing wrong. `tab` is the group it belongs to, `index` and `name` locate it within that group,
  and `line` is a line in the author's own box — each fragment is authored standalone, so there is no
  offset to apply. `column` comes with it when the fault is an element of the template.
  """
  @type fault :: %{
          required(:tab) => :template | :events | :infos | :helpers | :page,
          required(:index) => non_neg_integer() | nil,
          required(:name) => String.t() | nil,
          required(:line) => pos_integer() | nil,
          optional(:column) => pos_integer() | nil,
          required(:message) => String.t()
        }

  @typedoc "Where an Error Page's fault is: an entry, or what all of them compile with."
  @type error_page_part ::
          {:status, ErrorStatus.t()} | :error_pages | :root_layout_template | :helpers

  @doc """
  Checks one page's code.

  Takes the same shape `LiveViewCompiler` takes — `:template`, `:events`, `:infos`, `:state`,
  `:helpers` — and fills in the rest, because none of it affects whether the code compiles.

  `opts` takes `:stored`, the record being edited (or a map with its code fields), so an entry it
  already holds keeps its signature state, or `:source`, the code fields of the row a copy is made
  from; see "The code checked is a candidate" above.

  Returns `:ok`, or every fault it can attribute. Fragment faults are reported together so an author
  fixing three typos is told about three typos; a module-level fault is reported alone, because
  everything after the first one is noise.
  """
  @spec check(map(), keyword()) :: :ok | {:error, [fault()]}
  def check(page, opts \\ []) when is_map(page) do
    params = params(page, signing(opts))

    result =
      case fragment_faults(params) do
        [] -> module_faults(params)
        faults -> {:error, faults}
      end

    announce(result, :page)
  end

  @doc """
  Checks one Error Page's code: its `:error_pages` with their layouts, its `:root_layout_template` and
  its `:helpers`, compiled into one module by `ErrorCompiler`'s own stages, as `check/2` compiles a
  page.

  The fault comes with where it is: the status of the entry, `:root_layout_template` or `:helpers`,
  and `:error_pages` when no part fails on its own or the compile took too long. Code that compiles
  costs one compile. Code that does not is compiled again in parts, to find which one it was.

  `opts` takes `:stored` or `:source`, as `check/2` does.
  """
  @spec error_page(map(), keyword()) :: :ok | {:error, {error_page_part(), fault()}}
  def error_page(error_page, opts \\ []) when is_map(error_page) do
    params = %{
      title: "code_check",
      site: "code_check",
      error_module: nil,
      error_pages: Map.get(error_page, :error_pages) || [],
      root_layout_template: presence(Map.get(error_page, :root_layout_template)),
      helpers: listed(error_page, :helpers, signing(opts))
    }

    result =
      case params.helpers |> Enum.with_index() |> Enum.flat_map(&helper_fault/1) do
        [] -> error_page_fault(params)
        [fault | _rest] -> {:error, {:helpers, fault}}
      end

    announce(result, :error_page)
  end

  @doc """
  Whether a TEMPLATE is HEEx the compiler will take.

  THE TOKENIZER IS NOT THE COMPILER, and until this existed the tokenizer was the only thing the
  editor asked. `MishkaCmsCore.Runtime.Authoring.Tree.parse/1` accepts `{@a + }` — the braces
  delimit an expression and the expression is a token to it — and HEEx refuses it. So hand-written
  markup went into the document, into a draft and into the live record, and the failure surfaced
  later as a site that would not compile, in a log nobody was looking at.

  This is `check/2`'s syntax half on its own: `Phoenix.LiveView.TagEngine.compile/2`, which is the
  call every one of this runtime's compilers makes, with no module built around it. It costs
  milliseconds rather than the second a full page compile does, which is what lets it sit in front of
  every Apply in the code drawer rather than only in front of a publish.

  What it CANNOT catch is anything semantic — an undefined function, a component called with the
  wrong attrs — because none of that is decided until the module is compiled. `check/2` is where
  those are caught, for a page; the class this catches is the class the tokenizer lets through.
  """
  @spec template(String.t() | nil) :: :ok | {:error, fault()}
  def template(nil), do: :ok

  def template(heex) when is_binary(heex) do
    heex |> read_template() |> announce(:template)
  end

  def template(_heex), do: :ok

  defp read_template(heex) do
    _ast =
      Phoenix.LiveView.TagEngine.compile(heex,
        line: 1,
        indentation: 0,
        file: @template_file,
        caller: template_env(),
        trim: true,
        tag_handler: Phoenix.LiveView.HTMLEngine
      )

    :ok
  rescue
    error -> {:error, fault(:template, nil, nil, error_line(error), describe(error))}
  end

  defp announce(result, kind) do
    outcome = if result == :ok, do: :ok, else: :error
    :telemetry.execute(@checked, %{}, %{kind: kind, outcome: outcome})
    result
  end

  @doc """
  Whether a template nests only what the placement rules allow, asked of the markup an author typed
  or pasted before it replaces the document.

  `<p>words <.form>…</.form></p>` tokenizes and compiles, and a browser closes the `<p>` in front of
  the form, so the canvas draws the form beside the paragraph while the Layers and Code views keep it
  inside. `Containment.misplaced/2` asks the placement rules of a whole tree; this reads the markup
  into one and returns the first element they refuse, at the line and column it opens at, with the
  words a refused drop gives.

  `opts` takes `:components`, the kit catalog the editor places with. A kit component is the element
  its own markup opens with, so Chelekom's Form Wrapper is a `<form>` only when its row is handed
  over; without it the CMS's own `<.form>` and `<.input>` are still read.

  This is separate from `check/2`, which a page's save asks of markup that is already stored: a
  stored page that nests wrongly must still save.

  Markup the tokenizer cannot read is `:ok` here, because `Tree.parse/1` reports it.
  """
  @spec placement(String.t() | nil, keyword()) :: :ok | {:error, fault()}
  def placement(heex, opts \\ [])

  def placement(heex, opts) when is_binary(heex) do
    with {:ok, tree} <- Tree.parse(heex),
         {node, message} <- Containment.misplaced(tree, Keyword.take(opts, [:components])) do
      {line, column} = opens_at(tree, heex, node)
      {:error, :template |> fault(nil, nil, line, message) |> Map.put(:column, column)}
    else
      _readable_and_in_place -> :ok
    end
  end

  def placement(_heex, _opts), do: :ok

  # The tree keeps no positions, so the element is placed by its index among the tree's elements in
  # the tokenizer's list. When the two lists differ in length the element has no place rather than a
  # wrong one.
  defp opens_at(tree, heex, %Node{id: id}) do
    elements = tree |> Tree.walk() |> Enum.filter(&(&1.kind in Node.container_kinds()))
    positions = HtmlTokenizer.element_positions(heex)

    with true <- length(elements) == length(positions),
         index when is_integer(index) <- Enum.find_index(elements, &(&1.id == id)) do
      Enum.at(positions, index)
    else
      _unplaced -> {nil, nil}
    end
  end

  # `Phoenix.Component` imported, because a template may call `render_slot/1` or one of the function
  # components the runtime's own modules import — the engine resolves `<.foo>` against the caller.
  defp template_env do
    # Inside the function on purpose: the `__ENV__` returned below has to carry the import.
    # credo:disable-for-next-line Jump.CredoChecks.TopLevelAliasImportRequire
    import Phoenix.Component, warn: false
    __ENV__
  end

  @doc "Whether the page's code compiles. For a caller that does not want to render the reasons."
  @spec ok?(map()) :: boolean()
  def ok?(page), do: check(page) == :ok

  @doc """
  The fault of a template `LiveViewCompiler.draw_template/2` or `draw_html_template/2` did not draw:
  what the compiler refuses in it, at the author's line. `nil` when it compiled and failed as it was
  drawn, for want of an assign a live page is handed.
  """
  @spec drawing_fault(LiveViewCompiler.failure()) :: fault() | nil
  def drawing_fault(%{stage: :compile, error: error}),
    do: fault(:template, nil, nil, error_line(error), describe(error))

  def drawing_fault(%{stage: :draw, error: %CompileError{} = error, diagnostics: diagnostics}),
    do: %{compile_fault(error, diagnostics, LiveViewCompiler) | tab: :template}

  def drawing_fault(%{stage: :draw}), do: nil

  @doc """
  The fault in what a compile of `module` answers when it is refused: the exception, and the
  diagnostics that hold the sentence it does not.
  """
  @spec compile_fault(Exception.t(), [map()], module()) :: fault()
  def compile_fault(error, diagnostics, module) do
    case Enum.find(diagnostics, &(&1.severity == :error)) do
      %{message: message} = diagnostic ->
        fault(:page, nil, nil, diagnostic_line(diagnostic), unname(message, module))

      nil ->
        fault(:page, nil, nil, error_line(error), unname(Exception.message(error), module))
    end
  end

  @doc """
  One line of prose for a fault, the way it should read above the box it belongs to.
  """
  @spec message(fault()) :: String.t()
  def message(%{name: name, line: line, message: message})
      when is_binary(name) and is_integer(line),
      do: gettext("{$name}, line {$line}: {$message}", name: name, line: line, message: message)

  def message(%{name: name, message: message}) when is_binary(name),
    do: gettext("{$name}: {$message}", name: name, message: message)

  def message(%{line: line, message: message}) when is_integer(line),
    do: gettext("Line {$line}: {$message}", line: line, message: message)

  def message(%{message: message}), do: message

  defp params(page, signing) do
    %{
      title: "code_check",
      page_module: nil,
      template: Map.get(page, :template) || "",
      events: listed(page, :events, signing),
      infos: listed(page, :infos, signing),
      state: listed(page, :state, signing),
      helpers: listed(page, :helpers, signing)
    }
  end

  defp signing(opts) do
    case Keyword.fetch(opts, :source) do
      {:ok, %{} = source} -> {:source, source}
      _not_a_copy -> {:stored, Keyword.get(opts, :stored)}
    end
  end

  defp listed(page, key, signing) do
    page
    |> Map.get(key)
    |> case do
      list when is_list(list) -> Enum.map(list, &normalize/1)
      _other -> []
    end
    |> signed(key, signing)
  end

  defp signed(entries, key, {:source, source}),
    do: CodeSignature.carry(entries, Map.get(source, key))

  defp signed(entries, key, {:stored, %{} = stored}),
    do: CodeSignature.put_new(entries, Map.get(stored, key))

  defp signed(entries, _key, {:stored, _none}), do: CodeSignature.put_new(entries, nil)

  defp normalize(%{} = entry) do
    %{
      name: field(entry, :name) || "",
      args: field(entry, :args) || "",
      code: field(entry, :code) || ""
    }
  end

  defp field(entry, key), do: Map.get(entry, key) || Map.get(entry, Atom.to_string(key))

  # THE PRECISE PASS. Each fragment is parsed on its own, so a fault carries the tab, which entry it
  # is and a line the author can find — none of which survives being spliced into a module.
  defp fragment_faults(params) do
    Enum.flat_map([{:events, params.events}, {:infos, params.infos}], fn {tab, entries} ->
      entries |> Enum.with_index() |> Enum.flat_map(&body_fault(tab, &1))
    end) ++
      (params.state |> Enum.with_index() |> Enum.flat_map(&state_fault/1)) ++
      (params.helpers |> Enum.with_index() |> Enum.flat_map(&helper_fault/1)) ++
      template_fault(params.template)
  end

  # The template is compiled on its own, as `template/1` compiles it, so a syntax error in it is
  # reported at the author's line. In the page's module the confirmation region
  # `LiveViewCompiler.confirmable/3` puts in front of it moves every line down.
  defp template_fault(template) do
    case template(template) do
      :ok -> []
      {:error, fault} -> [fault]
    end
  end

  # AN EMPTY BODY IS NOT AN EMPTY HANDLER. It parses, it compiles, and the clause returns `nil` —
  # which LiveView answers with a crash on the first click, naming a return value the author never
  # wrote. Saying so here is the only place the sentence can be useful.
  defp body_fault(tab, {entry, index}) do
    if blank?(entry.code) do
      [
        fault(
          tab,
          index,
          entry.name,
          nil,
          gettext("This handler has no code. It must end in \\{:noreply, socket\\}.")
        )
      ]
    else
      parse_fault(tab, index, entry.name, entry.code)
    end
  end

  # A STATE ENTRY IS ONE EXPRESSION, its first value. An empty one would start the page with `nil`
  # under a name the author meant to give a value, so it is said here, beside the box.
  defp state_fault({entry, index}) do
    case blank?(entry.code) do
      true ->
        [
          fault(
            :state,
            index,
            entry.name,
            nil,
            gettext("This value has no code. Write the expression it starts with, like 0.")
          )
        ]

      false ->
        parse_fault(:state, index, entry.name, entry.code)
    end
  end

  defp helper_fault({helper, index}) do
    args_fault =
      case blank?(helper.args) do
        true -> []
        false -> parse_fault(:helpers, index, helper.name, "helper(#{helper.args})")
      end

    body_fault =
      case blank?(helper.code) do
        true ->
          [
            fault(:helpers, index, helper.name, nil, gettext("This helper has no code."))
          ]

        false ->
          parse_fault(:helpers, index, helper.name, helper.code)
      end

    args_fault ++ body_fault
  end

  defp parse_fault(tab, index, name, source) do
    case Code.string_to_quoted(source, file: "#{tab}") do
      {:ok, _ast} ->
        []

      {:error, {meta, message, token}} ->
        [fault(tab, index, name, line(meta), text(message, token))]
    end
  end

  # THE BACKSTOP. Everything the parser cannot know — an undefined function, a bad arity, a helper
  # that shadows a callback — only shows up when the module is really compiled, so it is really
  # compiled, under a name of its own and with a budget, then thrown away.
  # A NAME OF ITS OWN, SO NOTHING HAS TO WAIT. Two earlier attempts got this wrong and both are worth
  # remembering. One shared name meant two concurrent checks purged each other's module out from
  # under the compile, reported as a syntax error nobody wrote. Serialising them on a lock fixed that
  # and replaced it with something worse: every page save in the system queued behind every other
  # one, and a suite that creates pages in sixteen parallel cases took twice as long and failed
  # fourteen tests on ExUnit's own timeout.
  #
  # A name made for each check has neither problem and is never given back: the atom stays, and so do
  # the entries a module's functions leave in the VM's tables, about 6 KB a check. So the names are
  # these, each held by the process that compiles under it and free again the moment that process
  # ends, however it ends. A name that Elixir has not yet let go of is passed over, and a check that
  # finds none free makes one, as every check did.
  @candidates for number <- 1..64, do: Module.concat(__MODULE__, "C#{number}")
  @registry MishkaCms.ModuleCompilerHandlerRegistry

  defp under_name(fun) do
    case Enum.find(@candidates, &held?/1) do
      nil ->
        fun.(new_candidate())

      name ->
        result = fun.(name)
        let_go(name)
        result
    end
  end

  defp held?(name) do
    with {:ok, _owner} <- Registry.register(@registry, {__MODULE__, name}, nil),
         true <- Module.open?(name) do
      let_go(name)
      false
    else
      false -> true
      {:error, {:already_registered, _pid}} -> false
    end
  end

  defp let_go(name), do: Registry.unregister(@registry, {__MODULE__, name})

  # A number of the VM's own, not text from a request.
  # sobelow_skip ["DOS.ModuleConcat"]
  defp new_candidate,
    do: Module.concat(__MODULE__, "Check#{System.unique_integer([:positive])}")

  defp module_faults(params) do
    case within_budget(&compile(%{params | page_module: &1})) do
      :ok -> :ok
      {:error, fault} -> {:error, [fault]}
    end
  end

  defp error_page_fault(params) do
    case within_budget(&blamed(%{params | error_module: &1})) do
      {:error, %{} = out_of_time} -> {:error, {:error_pages, out_of_time}}
      result -> result
    end
  end

  defp blamed(params) do
    with {:error, fault} <- compile_error_page(params) do
      {:error, params |> parts() |> Enum.find_value({:error_pages, fault}, &part_fault/1)}
    end
  end

  # What every entry compiles with first, then each entry alone.
  defp parts(params) do
    [
      {:helpers, %{params | error_pages: [], root_layout_template: nil}},
      {:root_layout_template, %{params | error_pages: []}}
      | Enum.map(params.error_pages, &{{:status, &1.status}, %{params | error_pages: [&1]}})
    ]
  end

  defp part_fault({part, params}) do
    case compile_error_page(params) do
      :ok -> nil
      {:error, fault} -> {part, fault}
    end
  end

  defp within_budget(fun) do
    task = Task.async(MishkaGervaz.Messages.in_caller_locale(fn -> under_name(fun) end))

    case Task.yield(task, @compile_budget) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} ->
        result

      _timeout ->
        {:error,
         fault(
           :page,
           nil,
           nil,
           nil,
           gettext("This took too long to compile. Something in it is probably looping.")
         )}
    end
  end

  defp compile(params) do
    params
    |> stage(:page, &LiveViewCompiler.build_assigns/1)
    |> stage(:template, &LiveViewCompiler.build_page_forms/1)
    |> stage(:events, &LiveViewCompiler.build_event_handlers/1)
    |> stage(:infos, &LiveViewCompiler.build_info_handlers/1)
    |> stage(:state, &LiveViewCompiler.build_page_state/1)
    |> stage(:template, &LiveViewCompiler.build_renders/1)
    |> stage(:helpers, &LiveViewCompiler.build_helpers/1)
    |> load(params.page_module, :page, &LiveViewCompiler.create_module_ast/1)
  end

  defp compile_error_page(params) do
    params
    |> stage(:page, &ErrorCompiler.build_error_information/1)
    |> stage(:template, &ErrorCompiler.build_layout_functions/1)
    |> stage(:template, &ErrorCompiler.build_render_functions/1)
    |> stage(:helpers, &ErrorCompiler.build_helpers/1)
    |> load(params.error_module, :error_page, &ErrorCompiler.create_module_ast/1)
  end

  defp stage({:error, _fault} = error, _tab, _fun), do: error

  defp stage(input, tab, fun) do
    fun.(input)
  rescue
    error -> {:error, fault(tab, nil, nil, error_line(error), describe(error))}
  end

  # Elixir's own syntax errors lead with "token missing on <file>:25:9:" and draw the line under
  # it; the sentence an author needs is their description, "missing terminator: )".
  defp describe(%error{description: description})
       when error in [SyntaxError, TokenMissingError, MismatchedDelimiterError],
       do: description

  # A template the tag engine's parser has no clause for. Since phoenix_live_view 1.2.17 a block
  # with no end is its own parse error with a line, so this is only the fallback for any other.
  defp describe(%FunctionClauseError{}),
    do: gettext("It could not be read. Look for a tag or a block that is not closed.")

  defp describe(error), do: trim_file(Exception.message(error))

  # The HEEx engine names the fake file it was handed, which is a compiler implementation detail
  # standing between the author and "unmatched closing tag". It appears leading — which is noise and
  # goes — and again inside the sentence, where it is doing the work of a noun and is given one.
  defp trim_file(message) do
    message
    |> String.replace(~r/^mishka_cms_runtime_[a-z_]*[^:]*:\d+:\d+:\s*/, "")
    |> String.replace(~r/mishka_cms_runtime_[a-z_]*\d*/, gettext("the template"))
  end

  defp load({:error, _fault} = error, _module, _kind, _create_ast), do: error

  # THE SAME CODE IS COMPILED ONCE. A module that compiled before, while nothing it consulted has
  # changed, compiles again to the same answer, so `CodeCheckMemo` answers instead. See there for
  # what an entry stands on.
  defp load(built, module, kind, create_ast) do
    ast = create_ast.(built)
    key = CodeCheckMemo.key(ast, module)

    case CodeCheckMemo.recall(key, kind) do
      :hit -> :ok
      _miss_or_off -> compiled(ast, key, module)
    end
  end

  # `Code.compile_quoted/2` reports a semantic error as "cannot compile module … (errors have been
  # logged)" and puts the sentence the author needs on the logger instead. `with_diagnostics/1` hands
  # it back, so "undefined function no_such_fn/1" reaches the box that has the call in it rather than
  # the server console.
  # Compiling the admin's own code is what this check is for.
  # sobelow_skip ["RCE.Compile"]
  defp compiled(ast, key, module) do
    purge(module)
    :ok = CodeCheckMemo.reset()
    watched = CodeCheckMemo.watched(ast)

    {result, diagnostics} =
      Code.with_diagnostics(fn ->
        try do
          Code.compile_quoted(watched, "code_check")
          :ok
        rescue
          error -> {:raised, error}
        end
      end)

    if result == :ok, do: CodeCheckMemo.keep(key, module)
    outcome(result, diagnostics, module)
  after
    purge(module)
  end

  defp outcome(:ok, _diagnostics, _module), do: :ok

  defp outcome({:raised, error}, diagnostics, module),
    do: {:error, compile_fault(error, diagnostics, module)}

  # The rehearsal module's name is `C2` and nothing else in the world calls the page that. It
  # turns up in the middle of otherwise readable sentences — "expected …CodeCheck.C2 to define
  # such a function" — so it is spelled the way the author thinks of it.
  defp unname(message, module) when is_binary(message),
    do: String.replace(message, inspect(module), gettext("this code"))

  defp unname(message, _module), do: message

  defp diagnostic_line(%{position: {line, _column}}), do: line
  defp diagnostic_line(%{position: line}) when is_integer(line) and line > 0, do: line
  defp diagnostic_line(_diagnostic), do: nil

  # A CHECK MUST LEAVE NOTHING BEHIND — the code, at least; the name is an atom and stays. Purged on
  # both sides of the compile: before, in case an earlier check under this name was killed by the
  # budget, and after, so nothing that was only ever a rehearsal is left loaded.
  defp purge(module) do
    :code.delete(module)
    :code.purge(module)
    :ok
  end

  defp error_line(%{line: line}) when is_integer(line), do: line
  defp error_line(%{meta: meta}) when is_list(meta), do: line(meta)
  defp error_line(_error), do: nil

  defp line(meta) when is_list(meta), do: Keyword.get(meta, :line)
  defp line(_meta), do: nil

  defp text(message, token) when is_binary(message) and is_binary(token),
    do: String.trim(message <> token)

  defp text(message, _token) when is_binary(message), do: String.trim(message)
  defp text(message, _token), do: inspect(message)

  defp blank?(value), do: is_nil(value) or String.trim(to_string(value)) == ""

  defp fault(tab, index, name, line, message) do
    %{
      tab: tab,
      index: index,
      name: presence(name),
      line: line,
      message: message
    }
  end

  defp presence(nil), do: nil
  defp presence(""), do: nil
  defp presence(name), do: name
end
