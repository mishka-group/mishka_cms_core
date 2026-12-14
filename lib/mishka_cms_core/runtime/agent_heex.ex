# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.AgentHeex do
  @moduledoc ~S"""
  The Elixir a HEEx template may hold when an agent wrote it: every template an agent's call brings
  to a page, a layout, a component, an error page or one of their drafts, and whatever a caller such
  as the builder holds to the same rule (an agent's edits and snippets, and any snippet while the
  deployment's `:page_code` switch is off).

  ## Why the HEEx itself is checked

  Every expression in a template runs on the server when the page renders. `<%= System.cmd("id", []) %>`
  and `{File.read!("/etc/passwd")}` are as much code as a helper is, but a template carries no
  signature (`MishkaCmsCore.Runtime.Authoring.CodeSignature` signs `events`, `infos`, `state` and
  `helpers`). So what an agent puts in a template is checked before it is stored:
  `MishkaCmsCore.Runtime.Resources.Validations.CodeChange` runs `check/2` on every create and
  update of those resources whose call is an agent's (`agent?/1`).

  ## The rule

  An agent builds pages with the same expressions the runtime offers every template, and nothing
  else. Each expression may:

    * read an assign (`@title`, `@post.title`, `@form[:email]`) or a variable `:for` or `:let`
      bound (`item.name`), but never `@socket`;
    * hold literals, lists, maps, tuples and strings with `#{...}` in them;
    * compare, join and do arithmetic (`==`, `&&`, `<>`, `+`, `in`, `|>` and the rest), and branch
      or loop with `if`, `unless`, `case`, `cond` and `for`, or the `:if` and `:for` attributes;
    * call the helpers the runtime imports into every template
      (`MishkaCmsCore.Runtime.LiveViewHelpers.imports/1`: `t`, `site_path`, `component`, `captcha`,
      `sign_in_providers`, `rich_content`, `csp_nonce`), a few pure `Kernel` functions
      (`to_string`, `is_nil`, `length`, `max`, `round` ...) and `Phoenix.LiveView.JS` (`JS.push/1`,
      `JS.toggle/1` ...).

  Anything else is refused with a sentence that names the expression and what it does: a call on
  any other module (`System.cmd/2`, `File.read!/1`, `:os.cmd/1`, `Code.eval_string/1`), a bare call
  such as `apply/3` or `send/2`, a module named as a value, an anonymous function, a capture, a
  call through a variable, a remote component tag (`<System.halt />`) and an EEx block's middle
  clause other than `<% else %>`. Code that cannot be read as one expression is refused too.

  An expression the document already held is not asked again, so an agent may move or copy what a
  person wrote, and its edit is never refused for code around it.

  ## Who it holds

    * an agent, always: a call whose context carries `shared.hub` (`agent?/1`), on a template it
      types itself. A draft the builder forks or writes from its tree (`page_code: :fork` or
      `:builder`), a record copied whole (`:copy`), a published draft (`:publish`) and a package's
      own content (`:package`) are not typed by the agent and are not asked again here: the builder
      holds its own writes to this rule with the document as it was.
    * with `config :mishka_cms_core, :page_code, :off`, every template typed by hand is refused
      outright, an agent's and a person's alike (`CodeChange`).

  A person who may write code, saving with the switch on, follows the page rules as before: the
  resource's policies decide who may write, and the code signing rules decide what runs.

  ## Elixir fields

  An agent writes no Elixir at all: a helper, an event or info handler, a first value in `state`, a
  component's `body`, `prelude` or clause is code the server compiles and runs, and only a person
  writes it. `CodeChange` refuses every snippet the record did not already hold with
  `code_refusal/0`; one it held may stay, move or be copied.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Authoring.{Markup, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.{Node, Serializer}
  alias MishkaCmsCore.Runtime.LiveViewHelpers

  @helpers nil |> LiveViewHelpers.imports() |> Keyword.keys() |> Enum.uniq()

  @kernel [
    :to_string,
    :is_nil,
    :is_binary,
    :is_list,
    :is_map,
    :is_atom,
    :is_integer,
    :is_number,
    :is_boolean,
    :length,
    :map_size,
    :elem,
    :hd,
    :tl,
    :max,
    :min,
    :abs,
    :round,
    :trunc,
    :div,
    :rem
  ]

  @forms [:if, :unless, :case, :cond, :for, :__block__, :->, :<-, :when, :^, :|, :"::"]
  @data [:{}, :%{}, :<<>>, :.., :..//]

  @operators [
    :==,
    :!=,
    :===,
    :!==,
    :<,
    :>,
    :<=,
    :>=,
    :&&,
    :||,
    :!,
    :and,
    :or,
    :not,
    :in,
    :<>,
    :++,
    :--,
    :+,
    :-,
    :*,
    :/,
    :|>
  ]

  @allowed MapSet.new(@helpers ++ @kernel ++ @forms ++ @data ++ @operators)
  @js [[:JS], [:Phoenix, :LiveView, :JS]]
  @hidden [:socket]

  @doc """
  `:ok` when every expression `heex` brings that `before` did not hold is one this module allows,
  or `{:error, sentence}` naming the first that is not. Both are a parsed
  `MishkaCmsCore.Runtime.Authoring.Tree` or HEEx source; `before` is `nil` for something new, or a
  list of them when the record held several templates (an error page's).

      MishkaCmsCore.Runtime.AgentHeex.check(~S|<h1>{@title}</h1>|)
      #=> :ok

      MishkaCmsCore.Runtime.AgentHeex.check(~S|<p>{System.cmd("id", [])}</p>|)
      #=> {:error, "System.cmd(\\"id\\", []) cannot be written here: it calls System.cmd/2. ..."}
  """
  @spec check(Tree.t() | String.t(), Tree.t() | String.t() | [Tree.t() | String.t()] | nil) ::
          :ok | {:error, String.t()}
  def check(heex, before \\ nil) do
    with {:ok, now} <- read(heex),
         {:ok, was} <- read(before) do
      now
      |> brought(was)
      |> Enum.find_value(:ok, &refusal/1)
    end
  end

  @doc """
  Why an agent's write of Elixir was refused, as a sentence the agent reads as plain text.
  """
  @spec code_refusal() :: String.t()
  def code_refusal do
    plain(
      gettext_noop(
        "An agent cannot write Elixir code: a person writes it in the admin. An agent may keep, move or copy the code this record already holds."
      )
    )
  end

  @doc """
  Whether a call is an agent's: its context carries `shared.hub`, as the CMS hub's door sets it.
  Takes an Ash changeset's or action input's `context`.
  """
  @spec agent?(map() | nil) :: boolean()
  def agent?(%{shared: %{hub: %{}}}), do: true
  def agent?(_context), do: false

  defp read(nil), do: {:ok, %{expressions: [], middles: [], tags: []}}

  defp read(sources) when is_list(sources) do
    Enum.reduce_while(sources, read(nil), fn source, {:ok, held} ->
      case read(source) do
        {:ok, read} -> {:cont, {:ok, Map.merge(held, read, fn _key, a, b -> a ++ b end)}}
        {:error, _unreadable} -> {:cont, {:ok, held}}
      end
    end)
  end

  defp read(%Tree{} = tree) do
    heex = Serializer.serialize(tree)

    {:ok,
     %{
       expressions: Markup.expressions(heex),
       middles: middles(heex),
       tags: remote_tags(tree)
     }}
  end

  defp read(heex) when is_binary(heex) do
    case Tree.parse(String.trim(heex)) do
      {:ok, tree} -> read(tree)
      _unreadable -> {:error, plain(gettext_noop("This HEEx could not be read."))}
    end
  end

  defp brought(now, was) do
    [
      Enum.map(now.tags -- was.tags, &{:tag, &1}),
      Enum.map(now.middles -- was.middles, &{:middle, &1}),
      now.expressions |> Enum.reject(&(&1 in was.expressions)) |> Enum.map(&{:expression, &1})
    ]
    |> Enum.concat()
  end

  defp refusal({:tag, tag}),
    do:
      {:error,
       sentence("<" <> tag <> ">", plain(gettext_noop("calls a function of another module")))}

  defp refusal({:middle, "else"}), do: nil

  defp refusal({:middle, middle}),
    do:
      {:error,
       sentence("<% " <> middle <> " %>", plain(gettext_noop("is a clause only else may be")))}

  defp refusal({:expression, "end"}), do: nil

  defp refusal({:expression, expression}) do
    case Code.string_to_quoted(expression) do
      {:ok, quoted} ->
        quoted |> unsafe() |> refused(expression)

      {:error, _unreadable} ->
        {:error, sentence(expression, plain(gettext_noop("cannot be read as Elixir")))}
    end
  end

  defp refused(nil, _expression), do: nil
  defp refused(reason, expression), do: {:error, sentence(expression, reason)}

  defp sentence(expression, reason) do
    plain(
      gettext_noop(
        "{$expression} cannot be written here: it {$reason}. This HEEx may read assigns such as @title, loop and branch with :for and :if, and call {$helpers}."
      ),
      expression: expression,
      reason: reason,
      helpers: Enum.join(@helpers, ", ")
    )
  end

  # EEx's middle clauses, which `Markup.expressions/1` leaves out: `else`, and a `case` or `cond`
  # arm, whose head a `cond` runs.
  defp middles(heex) do
    case EEx.tokenize(heex) do
      {:ok, tokens} ->
        for {:middle_expr, _marker, chars, _meta} <- tokens,
            do: chars |> List.to_string() |> String.trim()

      _unreadable ->
        []
    end
  end

  # `<Module.function ...>` calls that module's function with the tag's attributes.
  defp remote_tags(tree) do
    for %Node{kind: :component, tag: tag} <- Tree.walk(tree),
        is_binary(tag),
        not String.starts_with?(tag, "."),
        do: tag
  end

  defp unsafe({:@, _meta, [{name, _var_meta, context}]}) when is_atom(name) and is_atom(context),
    do: hidden(name)

  defp unsafe({:__aliases__, _meta, parts}),
    do:
      plain(gettext_noop("names the module {$module}"),
        module: Enum.map_join(parts, ".", &to_string/1)
      )

  defp unsafe({{:., _dot, [{:__aliases__, _meta, parts}, _fun]}, _call, args})
       when parts in @js and is_list(args),
       do: first_unsafe(args)

  defp unsafe({{:., _dot, [Kernel, :to_string]}, _call, [arg]}), do: unsafe(arg)
  defp unsafe({{:., _dot, [Access, :get]}, _call, [_data, _key] = args}), do: first_unsafe(args)

  defp unsafe({{:., _dot, [receiver, field]}, meta, []} = node) when is_atom(field) do
    case meta[:no_parens] == true and field?(receiver) do
      true -> hidden(field) || unsafe(receiver)
      false -> called(node)
    end
  end

  defp unsafe({{:., _dot, _parts}, _meta, args} = node) when is_list(args), do: called(node)

  defp unsafe({name, _meta, context}) when is_atom(name) and is_atom(context) do
    case Atom.to_string(name) do
      "__" <> _special = special -> plain(gettext_noop("names {$name}"), name: special)
      _variable -> hidden(name)
    end
  end

  defp unsafe({name, _meta, args}) when name in [:fn, :&] and is_list(args),
    do: plain(gettext_noop("defines a function"))

  defp unsafe({name, _meta, args}) when is_atom(name) and is_list(args) do
    case MapSet.member?(@allowed, name) do
      true -> first_unsafe(args)
      false -> plain(gettext_noop("calls {$call}"), call: "#{name}/#{length(args)}")
    end
  end

  defp unsafe({left, right}), do: first_unsafe([left, right])
  defp unsafe(list) when is_list(list), do: first_unsafe(list)

  defp unsafe(atom) when is_atom(atom) do
    case :code.which(atom) do
      :non_existing -> hidden(atom)
      _module -> plain(gettext_noop("names the module {$module}"), module: inspect(atom))
    end
  end

  defp unsafe(literal) when is_binary(literal) or is_number(literal), do: nil
  defp unsafe(_other), do: plain(gettext_noop("is not an expression a template may hold"))

  defp first_unsafe(nodes), do: Enum.find_value(nodes, &unsafe/1)

  # A field is read off data: an assign, a variable, or a field or key of one. Off a module, it
  # would be a call of that module's function.
  defp field?({:__aliases__, _meta, _parts}), do: false
  defp field?(receiver) when is_atom(receiver), do: false
  defp field?(_receiver), do: true

  defp hidden(name) when name in @hidden,
    do: plain(gettext_noop("reads {$name}"), name: Atom.to_string(name))

  defp hidden(_name), do: nil

  defp called({{:., _dot, [receiver, fun]}, _meta, args}) when is_atom(fun),
    do:
      plain(gettext_noop("calls {$call}"),
        call: "#{module_name(receiver)}.#{fun}/#{length(args)}"
      )

  defp called(_node), do: plain(gettext_noop("calls a function chosen while the page renders"))

  defp module_name({:__aliases__, _meta, parts}), do: Enum.map_join(parts, ".", &to_string/1)
  defp module_name(module) when is_atom(module), do: inspect(module)
  defp module_name(_receiver), do: plain(gettext_noop("a module chosen while the page renders"))

  # An agent reads the sentence as plain text, so it carries no bidi isolates.
  defp plain(msgid, bindings \\ []), do: Localized.plain("default", msgid, bindings)
end
