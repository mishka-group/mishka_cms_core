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

  ## No script in the markup

  The site runs no inline script, so its pages stay within a strict Content Security Policy. An
  agent's template may not bring, read from the same parse of its HEEx:

    * a `<script>` tag, an `<object>` or `<embed>` with `data` or `src`, a
      `<meta http-equiv="refresh">` and a `<base href>`, which load a document or move every
      address of the page;
    * a `srcdoc` attribute, whose HTML an `<iframe>` runs as a page of its own;
    * an event handler attribute, `on` followed by letters only (`onclick`, `onload`), on a tag,
      a component or a slot, or in a literal map spread onto one (`{%{"onclick" => "..."}}`);
      a component's own `on_cancel` and every `phx-*` attribute stay allowed;
    * a `javascript:`, `vbscript:` or `data:text/html` address in `href`, `src` (an `<iframe>`'s
      too), `action`, `formaction`, `xlink:href`, `navigate` or `patch`, written as text or as a
      literal string (joined with `<>` or not), read as a browser reads it: character references
      decoded, spaces and control characters dropped, any letter case. A scheme a character
      reference still hides is refused too.

  Behaviour goes through `phx-click` and the other `phx-*` bindings with `JS` commands, or a JS
  hook a person wrote. Markup the document already held is not asked again.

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

  defp read(nil), do: {:ok, %{expressions: [], middles: [], tags: [], scripts: []}}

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
       tags: remote_tags(tree),
       scripts: scripts(tree)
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
      Enum.map(now.scripts -- was.scripts, &{:script, &1}),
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

  defp refusal({:script, markup}) do
    {:error,
     plain(
       gettext_noop(
         "{$markup} cannot be written here: it can run a script or load another page in the visitor's browser. Use phx-click and the other phx- bindings with JS commands instead."
       ),
       markup: markup
     )}
  end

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

  @url_attributes ~w(href src action formaction xlink:href navigate patch)

  # Markup that runs a script in the browser: what "No script in the markup" refuses.
  defp scripts(tree), do: tree |> Tree.walk() |> Enum.flat_map(&node_scripts/1)

  defp node_scripts(%Node{kind: kind, tag: tag, attrs: attrs})
       when kind in [:tag, :component, :slot] do
    element_scripts(tag, attrs) ++ Enum.flat_map(attrs, &attribute_scripts/1)
  end

  defp node_scripts(_node), do: []

  # An element that runs a script, or loads a document that may, whatever its attributes say.
  defp element_scripts(tag, attrs) when is_binary(tag) do
    named = Map.new(attrs, fn {name, value} -> {attribute_name(name), literal(value)} end)

    tag
    |> String.downcase()
    |> element_script(named)
    |> Enum.map(&("<" <> tag <> &1 <> ">"))
  end

  defp element_scripts(_tag, _attrs), do: []

  defp element_script("script", _named), do: [""]

  defp element_script(tag, named) when tag in ["object", "embed"],
    do: for(name <- ["data", "src"], Map.has_key?(named, name), do: " " <> name)

  defp element_script("meta", %{"http-equiv" => equiv}) when is_binary(equiv) do
    case equiv |> String.trim() |> String.downcase() do
      "refresh" -> [~s( http-equiv="refresh")]
      _other -> []
    end
  end

  defp element_script("base", named) when is_map_key(named, "href"), do: [" href"]
  defp element_script(_tag, _named), do: []

  defp attribute_name(name) when is_binary(name), do: String.downcase(name)
  defp attribute_name(name), do: name

  defp attribute_scripts({:root, {:expr, source}}) do
    case Code.string_to_quoted(source) do
      {:ok, {:%{}, _meta, pairs}} -> spread_scripts(pairs, source)
      {:ok, pairs} when is_list(pairs) -> spread_scripts(pairs, source)
      _not_literal -> []
    end
  end

  defp attribute_scripts({name, value}) when is_binary(name) do
    case name |> String.downcase() |> script?(literal(value)) do
      true -> [markup(name, value)]
      false -> []
    end
  end

  defp attribute_scripts(_other), do: []

  defp spread_scripts(pairs, source) do
    case Enum.any?(pairs, &spread_script?/1) do
      true -> ["{" <> source <> "}"]
      false -> []
    end
  end

  defp spread_script?({key, value}) when is_atom(key) or is_binary(key),
    do: key |> to_string() |> String.downcase() |> script?(constant(value))

  defp spread_script?(_other), do: false

  defp script?("srcdoc", _value), do: true

  defp script?("on" <> event, _value) when event != "",
    do: event |> String.to_charlist() |> Enum.all?(&(&1 in ?a..?z))

  defp script?(name, value) when name in @url_attributes and is_binary(value),
    do: script_url?(value)

  defp script?(_name, _value), do: false

  defp markup(name, {:string, value}), do: name <> "=\"" <> value <> "\""
  defp markup(name, {:expr, source}), do: name <> "={" <> source <> "}"
  defp markup(name, _boolean), do: name

  defp literal({:string, value}), do: value

  defp literal({:expr, source}) do
    case Code.string_to_quoted(source) do
      {:ok, quoted} -> constant(quoted)
      _unreadable -> nil
    end
  end

  defp literal(_boolean), do: nil

  # The text a literal string expression starts with, `<>` joins and interpolation included: what a
  # browser would see first, whatever follows.
  defp constant(value) when is_binary(value), do: value

  defp constant({:<>, _meta, [left, right]}) do
    case constant(left) do
      nil -> nil
      text -> text <> (constant(right) || "")
    end
  end

  defp constant({:<<>>, _meta, [first | _rest]}) when is_binary(first), do: first
  defp constant(_dynamic), do: nil

  @doc """
  Whether `value`, written as an address, runs a script or draws a page of its own in the visitor's
  browser: a `javascript:` or `vbscript:` one, or `data:text/html`. It is read as a browser reads an
  address: character references decoded, every space and control character dropped, any case. A
  scheme still holding `&` is a reference the decoder left, so it counts too. The head's stored tags
  (`MishkaCmsCore.Runtime.Seo.refused_tag/1`) are held to the same rule.

      MishkaCmsCore.Runtime.AgentHeex.script_url?("java\tscript:alert(1)")
      #=> true

      MishkaCmsCore.Runtime.AgentHeex.script_url?("/en/about#a:b")
      #=> false
  """
  @spec script_url?(String.t()) :: boolean()
  def script_url?(value) do
    url = value |> decoded() |> visible() |> String.downcase()

    case String.split(url, ":", parts: 2) do
      [scheme, rest] -> script_scheme?(scheme, rest)
      [_no_scheme] -> false
    end
  end

  defp script_scheme?(scheme, _rest) when scheme in ["javascript", "vbscript"], do: true
  defp script_scheme?("data", rest), do: String.starts_with?(rest, "text/html")
  defp script_scheme?(scheme, _rest), do: hidden_scheme?(scheme)

  # Before a path or a query an address can only be a scheme, so a `&` there is a reference the
  # decoder left (`&#106avascript:`); a fragment link (`#a&b:c`) is not one.
  defp hidden_scheme?(scheme) do
    head = scheme |> String.split(["/", "?"], parts: 2) |> hd()
    String.contains?(head, "&") and not String.starts_with?(head, "#")
  end

  defp decoded(value) do
    case :mochiweb_html.parse(
           ~s(<a href=") <> String.replace(value, ~s("), "&quot;") <> ~s("></a>)
         ) do
      {_tag, [{_name, decoded} | _rest], _children} -> decoded
      _unread -> value
    end
  end

  defp visible(url), do: for(<<byte <- url>>, byte > 32, into: "", do: <<byte>>)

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
