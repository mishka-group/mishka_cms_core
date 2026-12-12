# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.CodeCheckTest do
  @moduledoc """
  Telling an author their code is wrong, before a visitor finds out.

  Nothing between the page form and the BEAM reads author Elixir today, and all three ways it can be
  wrong are quiet: a page that does not precompile is not built when it is saved, a page whose module
  is loaded keeps serving the previous version when a recompile fails, and the recorded reason is
  read by nothing a human can see.

  The three classes below are the whole point, and only the first is a parse error — which is why
  parsing alone was never going to be the answer.

  ## Why this module is not async

  One test here reads `:code.all_loaded/0`, which is the whole VM's, and asserts that a check leaves
  no rehearsal module behind. Any other test that saves a page's code runs a check too, and run
  concurrently its in-flight module lands in the count — the baseline reads one, the check purges
  nothing of ours, and the test fails with `0 != 1` having found nothing wrong. A guarantee about a
  global can only be measured with the global to ourselves.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Text

  @moduletag :unit

  alias MishkaCmsCore.Runtime.Authoring.CodeCheck
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Test.Factory

  # The real Chelekom form rows, for the placement checks that read a kit component's own markup.
  setup_all do
    {:ok, kit: Factory.chelekom_rows(~w(chelekom-form-wrapper chelekom-simple-form))}
  end

  defp page(attrs), do: Map.merge(%{template: "<div>hi</div>"}, Map.new(attrs))

  defp faults(attrs) do
    {:error, faults} = CodeCheck.check(page(attrs))
    faults
  end

  describe "code that is fine" do
    test "a bare template" do
      assert CodeCheck.check(page([])) == :ok
    end

    test "an event, an info and a helper together" do
      assert CodeCheck.check(
               page(
                 events: [%{name: "inc", code: "{:noreply, socket}"}],
                 infos: [%{name: ":tick", code: "{:noreply, socket}"}],
                 helpers: [%{name: "double", args: "n", code: "n * 2"}]
               )
             ) == :ok
    end

    test "a helper of two arguments, which the compiler could not build until recently" do
      assert CodeCheck.check(page(helpers: [%{name: "add", args: "a, b", code: "a + b"}])) == :ok
    end

    test "a handler may use the params and socket the compiler injects" do
      assert CodeCheck.check(
               page(events: [%{name: "save", code: ~S|{:noreply, assign(socket, :p, params)}|}])
             ) == :ok
    end

    test "a page with no code at all" do
      assert CodeCheck.check(%{}) == :ok
    end

    test "string keys are accepted, because a form sends them" do
      assert CodeCheck.check(%{
               "template" => "<div>hi</div>",
               "events" => [%{"name" => "inc", "code" => "{:noreply, socket}"}]
             }) == :ok
    end
  end

  # CLASS ONE: it does not parse. The only class a parser alone would catch.
  describe "a syntax error" do
    test "is attributed to the entry it is in, with a line" do
      assert [fault] = faults(events: [%{name: "inc", code: "{:noreply, socket"}])

      assert fault.tab == :events
      assert fault.index == 0
      assert fault.name == "inc"
      assert fault.line == 1
      assert fault.message =~ "missing terminator"
    end

    test "carries the line within the author's own box, not within a generated module" do
      code = """
      socket =
        assign(socket, :a, 1)

      {:noreply, socket
      """

      assert [fault] = faults(events: [%{name: "inc", code: code}])
      assert fault.line == 4
    end

    test "every bad entry is reported, so three typos are three messages" do
      found =
        faults(
          events: [
            %{name: "a", code: "{:noreply, socket"},
            %{name: "b", code: "{:noreply, socket}"},
            %{name: "c", code: "case do"}
          ]
        )

      assert Enum.map(found, & &1.name) == ["a", "c"]
    end

    test "an info handler is checked the same way" do
      assert [%{tab: :infos, name: ":tick"}] =
               faults(infos: [%{name: ":tick", code: "{:noreply"}])
    end

    test "a helper's argument list is checked as an argument list" do
      assert [fault] = faults(helpers: [%{name: "h", args: "a,", code: ":ok"}])

      assert fault.tab == :helpers
      assert fault.message =~ "syntax error"
    end

    test "a broken template is attributed to the template" do
      assert [fault] = faults(template: "<div><span></div>")

      assert fault.tab == :template
      assert fault.message =~ "unmatched closing tag"

      refute fault.message =~ "mishka_cms_runtime_page",
             "the fake file name the engine was handed is not the author's problem"
    end
  end

  # CLASS TWO: it parses into a perfectly good AST and is not a program.
  describe "code that parses but cannot be compiled" do
    test "an undefined function is named" do
      assert [fault] = faults(events: [%{name: "e", code: "no_such_function_here(socket)"}])

      assert fault.tab == :page
      assert fault.message =~ "undefined function no_such_function_here/1"
    end

    test "a definition where an expression belongs is refused" do
      assert [fault] = faults(events: [%{name: "e", code: "def def def"}])
      assert fault.tab == :page
    end

    # WHAT `field-no-form` REALLY COSTS. A field carries the binding the form's `:let` supplied, so
    # a field left outside every form reads a variable nothing binds — and this validation runs on
    # the page's own action, which means the page cannot be stored at all until it is back inside
    # one. The audit's words are written from this.
    test "a bound field with no form around it is an undefined variable" do
      assert [fault] = faults(template: ~s(<div><.input field={f[:email]} type="text" /></div>))

      assert fault.message =~ ~s(undefined variable "f")
    end

    test "the same field naming itself outright compiles, which is why the two read differently" do
      assert CodeCheck.check(page(template: ~s(<div><input name="email" /></div>))) == :ok
    end
  end

  describe "a page with a form" do
    @form ~s(<.form :let={f} id="contact-form" as={:contact} for={assigns[:contact_form]} phx-change="contact-k7m2q-validate" phx-submit="contact-k7m2q-submit"><input name={f[:email].name} value={f[:email].value} /><button type="submit">Send</button></.form>)

    test "a handler body calling __page_forms__() passes, as the default code does" do
      events = [
        %{
          name: "contact-k7m2q-submit",
          code: LiveViewCompiler.form_handler_sample(:submit, "contact-k7m2q-submit")
        },
        %{
          name: "contact-k7m2q-validate",
          code: LiveViewCompiler.form_handler_sample(:validate, "contact-k7m2q-validate")
        }
      ]

      assert CodeCheck.check(page(template: @form, events: events)) == :ok
    end

    test "and so does one stored under the form's name before a rename" do
      code =
        "MishkaCmsCore.Runtime.PageForm.submit(socket, __page_forms__(), \"contact-k7m2q-submit\", params)"

      renamed = String.replace(@form, "contact-k7m2q", "enquiry-k7m2q")

      assert CodeCheck.check(
               page(template: renamed, events: [%{name: "contact-k7m2q-submit", code: code}])
             ) ==
               :ok
    end

    test "the default code passes for two forms built deep, one of them a kit wrapper" do
      template = """
      <section>
        <div class="card"><div class="grid"><div class="col">#{@form}</div></div></div>
        <.component component_name="kit-form" site="Global" :let={g} id="news-form" as={:news} for={assigns[:news_form]} phx-change="news-p3xa6-validate" phx-submit="news-p3xa6-submit">
          <div class="card"><div class="grid">
            <div class="col"><input name={g[:email].name} value={g[:email].value} /></div>
            <div class="col"><button type="submit">Join</button></div>
          </div></div>
        </.component>
      </section>
      """

      events =
        for event <- ~w(contact-k7m2q-submit news-p3xa6-validate news-p3xa6-submit) do
          kind = if String.ends_with?(event, "validate"), do: :validate, else: :submit
          %{name: event, code: LiveViewCompiler.form_handler_sample(kind, event)}
        end

      assert CodeCheck.check(page(template: template, events: events)) == :ok
    end

    test "an undefined function is still refused, with its line" do
      code = "_forms = __page_forms__()\nno_such_function_here(socket)"

      assert [fault] =
               faults(template: @form, events: [%{name: "contact-k7m2q-submit", code: code}])

      assert fault.tab == :page
      assert fault.line == 2
      assert fault.message =~ "undefined function no_such_function_here/1"
    end
  end

  # CLASS THREE: it compiles, and it is still wrong in a way the runtime reports as something else.
  describe "an empty handler" do
    test "is named, rather than left to crash on the first click" do
      assert [fault] = faults(events: [%{name: "inc", code: ""}])

      assert fault.tab == :events
      assert fault.message =~ "no code"
      assert fault.message =~ "{:noreply, socket}"
    end

    test "whitespace is empty too" do
      assert [%{message: message}] = faults(infos: [%{name: ":tick", code: "   \n  "}])
      assert message =~ "no code"
    end

    test "an empty helper body is named" do
      assert [%{tab: :helpers, message: message}] = faults(helpers: [%{name: "h", code: ""}])
      assert message =~ "no code"
    end

    test "a helper with no arguments is fine — that is a function of no arguments" do
      assert CodeCheck.check(page(helpers: [%{name: "pi", args: "", code: "3.14"}])) == :ok
    end
  end

  # Tells the test, while a check compiles, which process compiles it and under what name, and waits
  # there when it is asked to.
  defmodule Compiling do
    @moduledoc false
    defmacro tell do
      send(CodeCheckTest, {:compiling, self(), __CALLER__.module})
      :ok
    end

    defmacro tell_and_wait do
      send(CodeCheckTest, {:compiling, self(), __CALLER__.module})
      receive do: (:go -> :ok)
    end
  end

  # Each under an event name of its own: the same code twice is compiled once
  # (`MishkaCmsCore.Runtime.Authoring.CodeCheckMemo`), and these tests watch the compile itself.
  defp telling(macro) do
    code = "require #{inspect(Compiling)}; #{inspect(Compiling)}.#{macro}(); {:noreply, socket}"
    page(events: [%{name: "e#{System.unique_integer([:positive])}", code: code}])
  end

  defp compiling do
    receive do: ({:compiling, compiler, name} -> {compiler, name})
  end

  defp compiled_as, do: elem(compiling(), 1)

  # A name is an atom, and what its functions leave in the VM's tables, for good.
  describe "the names checks compile under" do
    @names MishkaCms.ModuleCompilerHandlerRegistry

    setup do
      Process.register(self(), CodeCheckTest)
      :ok
    end

    test "are the same ones over and over" do
      names =
        for _check <- 1..10 do
          assert CodeCheck.check(telling("tell")) == :ok
          compiled_as()
        end

      assert [_the_only_name] = Enum.uniq(names)
    end

    # Elixir makes a module to run a module's body in, and does not take it back.
    test "are the only modules a compile makes" do
      assert CodeCheck.check(page([])) == :ok
      assert Code.get_compiler_option(:module_definition) == :interpreted
    end

    test "are held by one check at a time" do
      checks =
        for _check <- 1..3, do: Task.async(fn -> CodeCheck.check(telling("tell_and_wait")) end)

      held = for _check <- checks, do: compiling()
      assert held |> Enum.uniq_by(&elem(&1, 1)) |> length() == 3

      Enum.each(held, fn {compiler, _name} -> send(compiler, :go) end)
      assert Task.await_many(checks, 60_000) == [:ok, :ok, :ok]
    end

    test "are free again when the check that held one is killed as it compiles" do
      check = spawn(fn -> CodeCheck.check(telling("tell_and_wait")) end)
      {compiler, name} = compiling()

      ref = Process.monitor(compiler)
      Process.exit(check, :kill)
      assert_receive {:DOWN, ^ref, :process, ^compiler, _killed}

      assert CodeCheck.check(telling("tell")) == :ok
      assert Registry.lookup(@names, {CodeCheck, name}) == []
      assert Registry.lookup(@names, {CodeCheck, compiled_as()}) == []
    end

    test "are not waited for: a check that finds none free compiles under one of its own" do
      names = for number <- 1..64, do: Module.concat(CodeCheck, "C#{number}")
      for name <- names, do: {:ok, _owner} = Registry.register(@names, {CodeCheck, name}, nil)

      assert CodeCheck.check(telling("tell")) == :ok
      refute compiled_as() in names
    end
  end

  describe "the check leaves nothing behind" do
    # A rehearsal must never be left loaded: none of the names checks compile under survives one.
    #
    # The count is the VM's, which is why this module is sync; see the moduledoc.
    test "no candidate module is left loaded" do
      before = :code.all_loaded() |> Enum.count(&candidate?/1)

      for _ <- 1..5,
          do:
            assert(
              CodeCheck.check(page(events: [%{name: "e", code: "{:noreply, socket}"}])) == :ok
            )

      assert :code.all_loaded() |> Enum.count(&candidate?/1) == before
    end

    defp candidate?({module, _file}),
      do: module |> Atom.to_string() |> String.starts_with?("Elixir.#{inspect(CodeCheck)}.C")

    test "checking twice in a row is not a redefinition" do
      assert CodeCheck.check(page([])) == :ok
      assert CodeCheck.check(page([])) == :ok
    end
  end

  # THE BUDGET MUST TIME THE COMPILE, NOT THE QUEUE. Checks are serialised on one candidate module
  # name, and the deadline used to start before the lock was acquired — so it covered however long
  # every check ahead of this one took. Sixteen at once, which is exactly what this suite's
  # `max_cases` produces, and ten of them reported a timeout none of them had. Two people saving at
  # the same time would have seen the same thing.
  describe "under contention" do
    @tag timeout: 180_000
    test "sixteen at once all answer correctly" do
      good = page([])
      bad = page(events: [%{name: "e", code: "{:noreply, socket"}])

      results =
        1..16
        |> Enum.map(fn index ->
          Task.async(fn ->
            case rem(index, 2) do
              0 -> {:good, CodeCheck.check(good)}
              1 -> {:bad, CodeCheck.check(bad)}
            end
          end)
        end)
        |> Task.await_many(150_000)

      for {:good, result} <- results, do: assert(result == :ok)

      for {:bad, result} <- results do
        assert {:error, [%{message: message} | _rest]} = result
        assert message =~ "missing terminator", "got #{message}"
      end
    end
  end

  # THE TOKENIZER IS NOT THE COMPILER, and it was the only thing the editor asked. `Tree.parse/1`
  # accepts `{@a + }` happily — the expression is a token to it — and HEEx refuses it, so hand-written
  # markup went into the document, into a draft and into the live record, and the failure surfaced as
  # a site that would not compile.
  #
  # This is the SYNTAX half of `check/1` alone: no module, no handlers, no `use MishkaCmsWeb`, which
  # is why it costs milliseconds and can sit in front of every Apply rather than only a publish.
  describe "template/1" do
    test "takes HEEx the compiler takes" do
      assert CodeCheck.template("<div>hi</div>") == :ok
      assert CodeCheck.template(~s(<div class="a">{@thing}</div>)) == :ok
      assert CodeCheck.template("<div>{@inner_content}</div>") == :ok
      assert CodeCheck.template("") == :ok
    end

    test "and refuses an expression that is not Elixir" do
      assert {:error, fault} = CodeCheck.template("<div>{@a + }</div>")
      assert fault.tab == :template
      assert byte_size(fault.message) > 0
    end

    test "an unclosed block is refused too" do
      assert {:error, _fault} = CodeCheck.template("<div>{if true do}</div>")
    end

    test "and a broken attribute expression" do
      assert {:error, _fault} = CodeCheck.template(~s|<div class={"a" <> }>x</div>|)
    end

    # An assign nothing defines is not a compile error — it is a runtime one, and a template written
    # against assigns the section supplies would be unusable if this refused it.
    test "an unknown assign is not a syntax error" do
      assert CodeCheck.template("<div>{@nobody_defines_this}</div>") == :ok
    end

    test "a message reads as prose, without the fake filename in it" do
      {:error, fault} = CodeCheck.template("<div>{@a + }</div>")

      refute CodeCheck.message(fault) =~ "mishka_cms_runtime"
    end

    test "Elixir that does not parse is reported at the author's line, in the parser's words" do
      template = "<div>\n  <p>hi</p>\n  <%= foo( %>\n</div>"

      assert {:error, %{tab: :template, line: 3, message: "missing terminator: )"}} =
               CodeCheck.template(template)

      assert [%{tab: :template, line: 3, message: "missing terminator: )"} = fault] =
               faults(template: template)

      assert unmarked(CodeCheck.message(fault)) == "Line 3: missing terminator: )"
    end
  end

  # Markup the tokenizer and the compiler take and a browser does not: `<p>words <.form>…</.form></p>`
  # saves, then the browser closes the `<p>` in front of the form and the canvas disagrees with the
  # Layers and Code views. The code drawer's Apply asks `placement/2` before it replaces the document.
  describe "placement/2" do
    @form ~s(<.form for={%{}} :let={_f}><.input name="email" value="" /></.form>)

    test "refuses a form in a paragraph at the line and column the form opens at" do
      source = ~s(<div>\n  <p class="p-6">words #{@form}</p>\n</div>)

      assert {:error, fault} = CodeCheck.placement(source)

      assert %{tab: :template, line: 2, column: 24, message: message} = fault
      assert unmarked(message) == "A `<p>` can only hold text and inline elements."

      assert String.at(Enum.at(String.split(source, "\n"), 1), 23) == "<"
    end

    test "refuses a kit form in a paragraph once the kit's rows are handed over", %{kit: kit} do
      source =
        ~s(<p>words <.component component_name="chelekom-form-wrapper" site="Global" for={%{}} /></p>)

      assert {:error, %{line: 1, column: 10, message: message}} =
               CodeCheck.placement(source, components: kit)

      assert unmarked(message) =~ "`<p>` can only hold text and inline elements"

      # Without its row a kit component is opaque, as it always was.
      assert CodeCheck.placement(source) == :ok
    end

    test "refuses a div, a list or a section in a paragraph, at the line and column it opens at" do
      for tag <- ~w(div ul section) do
        source = "<div>\n<p>x<#{tag}>y</#{tag}></p>\n</div>"

        assert {:error, %{tab: :template, line: 2, column: 5, message: message}} =
                 CodeCheck.placement(source),
               tag

        assert unmarked(message) == "A `<p>` can only hold text and inline elements.", tag
      end
    end

    test "refuses a form in a form, at the inner one" do
      assert {:error, %{line: 2, column: 8, message: message}} =
               CodeCheck.placement("<form>\n  <div><form></form></div>\n</form>")

      assert unmarked(message) =~ "inside another form"
    end

    test "places the element after an EEx block and a textarea, whose insides are not nodes" do
      source = """
      <div>
        <%= if @on do %><span>a</span><b>b</b><% end %>
        <textarea><i>x</i><u>y</u></textarea>
        <p>words #{@form}</p>
      </div>
      """

      assert {:error, %{line: 4, column: 12}} = CodeCheck.placement(source)
    end

    test "takes markup that nests only what HTML keeps nested", %{kit: kit} do
      source = """
      <div class="p-6">
        <p>line<br>two <img src="a.png"> <a href="/x">link</a> <input name="q"> <my-el>x</my-el> <del>old</del></p>
        <h3>Head <svg viewBox="0 0 1 1"></svg> <select><option>a</option></select> <button>go</button></h3>
        <h2>Head <small>sub</small></h2>
        <div><p>box</p>#{@form}</div>
        #{~s(<.component component_name="chelekom-form-wrapper" site="Global" for={%{}} />)}
      </div>
      """

      assert CodeCheck.placement(source) == :ok
      assert CodeCheck.placement(source, components: kit) == :ok
    end

    # The tokenizer's own refusal is `Tree.parse/1`'s to report, and it does so first.
    test "leaves markup nobody can read, and nothing at all, to the other checks" do
      assert CodeCheck.placement("<p>words <.form></p>") == :ok
      assert CodeCheck.placement("") == :ok
      assert CodeCheck.placement(nil) == :ok
    end
  end

  describe "ok?/1 and message/1" do
    test "ok?/1 answers without the reasons" do
      assert CodeCheck.ok?(page([]))
      refute CodeCheck.ok?(page(events: [%{name: "e", code: "{:noreply"}]))
    end

    test "message/1 reads as a sentence above the box it belongs to" do
      [fault] = faults(events: [%{name: "inc", code: "{:noreply, socket"}])
      assert unmarked(CodeCheck.message(fault)) =~ "inc, line 1:"

      [empty] = faults(events: [%{name: "inc", code: ""}])
      assert unmarked(CodeCheck.message(empty)) =~ "inc:"
    end
  end

  # A CHECK IS ASKED OF CODE BEFORE IT IS STORED, so before it is signed. It signs its own copy, and
  # the compiler's trust gate is left as strict as it was for code that is stored.
  describe "under a signing key" do
    setup do
      Application.put_env(:mishka_cms_core, :code_signing_key, "a-test-signing-key-long-enough")
      on_exit(fn -> Application.delete_env(:mishka_cms_core, :code_signing_key) end)
    end

    @handler %{name: "save", code: "{:noreply, socket}"}
    @helper %{name: "shout", args: "word", code: "String.upcase(word)"}

    test "a helper and a handler check clean, with no trust warning" do
      log =
        capture_log(fn ->
          assert CodeCheck.check(page(events: [@handler], helpers: [@helper])) == :ok
        end)

      refute log =~ "[CodeSignature]"
    end

    test "an entry the row stores unsigned is checked as it will run: inert, and warned" do
      planted = %{name: "planted", args: "", code: "no_such_helper_call()"}

      log =
        capture_log(fn ->
          assert CodeCheck.check(page(helpers: [planted, @helper]), stored: %{helpers: [planted]}) ==
                   :ok
        end)

      assert log =~ ~s([CodeSignature] helper "planted")
      refute log =~ ~s(helper "shout")
    end

    test "a copy is checked with its source's trust, by position" do
      planted = %{name: "planted", args: "", code: "no_such_helper_call()"}

      log =
        capture_log(fn ->
          assert CodeCheck.check(page(helpers: [planted]), source: %{helpers: [planted]}) == :ok
        end)

      assert log =~ ~s([CodeSignature] helper "planted")
    end

    test "the code checked is the code written, not an inert clause" do
      assert [fault] = faults(events: [%{name: "e", code: "no_such_function_here(socket)"}])
      assert fault.message =~ "undefined function no_such_function_here/1"

      assert [fault] = faults(helpers: [%{name: "h", args: "", code: "no_such_helper_call()"}])
      assert fault.message =~ "undefined function no_such_helper_call/0"
    end

    test "stored code with no signature is still inert at runtime, and warns" do
      handler = %{name: "save", code: "{:ran, socket}"}
      assert CodeCheck.check(page(events: [handler], helpers: [@helper])) == :ok

      log =
        capture_log(fn ->
          {_params, ast} =
            {%{events: [handler], helpers: [@helper]}, []}
            |> LiveViewCompiler.build_event_handlers()
            |> LiveViewCompiler.build_helpers()

          module = Module.concat(__MODULE__, "Stored#{System.unique_integer([:positive])}")
          Module.create(module, {:__block__, [], ast}, Macro.Env.location(__ENV__))

          assert module.shout("hi") == nil
          assert module.handle_event("save", %{}, :socket) == {:noreply, :socket}
        end)

      assert log =~ ~s([CodeSignature] handler "save" is not signed for this deployment)
      assert log =~ ~s([CodeSignature] helper "shout" is not signed for this deployment)
    end
  end
end
