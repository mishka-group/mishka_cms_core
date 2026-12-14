# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Copied from https://github.com/phoenixframework/phoenix_live_view/blob/main/lib/phoenix_live_view/html_formatter.ex
defmodule MishkaCmsCore.Runtime.Authoring.HtmlTokenizer do
  @moduledoc """
  Format HEEx templates from `.heex` files or `~H` sigils.

  This is a `mix format` [plugin](https://hexdocs.pm/mix/main/Mix.Tasks.Format.html#module-plugins).

  ## Setup

  Add it as a plugin to your `.formatter.exs` file and make sure to put
  the `heex` extension in the `inputs` option.

  ```elixir
  [
    plugins: [Phoenix.LiveView.HTMLFormatter],
    inputs: ["*.{heex,ex,exs}", "priv/*/seeds.exs", "{config,lib,test}/**/*.{heex,ex,exs}"],
    # ...
  ]
  ```

  > ### For umbrella projects {: .info}
  >
  > In umbrella projects you must also change two files at the umbrella root,
  > add `:phoenix_live_view` to your `deps` in the `mix.exs` file
  > and add `plugins: [Phoenix.LiveView.HTMLFormatter]` in the `.formatter.exs` file.
  > This is because the formatter does not attempt to load the dependencies of
  > all children applications.

  ### Editor support

  Most editors that support `mix format` integration should automatically format
  `.heex` and `~H` templates. Other editors may require custom integration or
  even provide additional functionality. Here are some reference posts:

    * [Formatting HEEx templates in VS Code](https://pragmaticstudio.com/tutorials/formatting-heex-templates-in-vscode)

  ## Options

    * `:line_length` - The Elixir formatter defaults to a maximum line length
      of 98 characters, which can be overwritten with the `:line_length` option
      in your `.formatter.exs` file.

    * `:heex_line_length` - change the line length only for the HEEx formatter.

      ```elixir
      [
        # ...omitted
        heex_line_length: 300
      ]
      ```

    * `:migrate_eex_to_curly_interpolation` - Automatically migrate single expression
      `<%= ... %>` EEx expression to the curly braces one. Defaults to true.

    * `:attribute_formatters` - Specify formatters for certain attributes.

      ```elixir
      [
        plugins: [Phoenix.LiveView.HTMLFormatter],
        attribute_formatters: %{class: ClassFormatter},
      ]
      ```

    * `:inline_matcher` - a list of regular expressions to determine if a component
      should be treated as inline.
      Defaults to `["link", "button"]`, which treats any component with `link`
      or `button` in its name as inline.
      Can be disabled by setting it to an empty list.

  ## Formatting

  This formatter tries to be as consistent as possible with the Elixir formatter
  and also take into account "block" and "inline" HTML elements.

  In the past, HTML elements were categorized as either "block-level" or
  "inline". While now these concepts are specified by CSS, the historical
  distinction remains as it typically dictates the default browser rendering
  behavior. In particular, adding or removing whitespace between the start and
  end tags of a block-level element will not change the rendered output, while
  it may for inline elements.

  The following links further explain these concepts:

  * https://developer.mozilla.org/en-US/docs/Glossary/Block-level_content
  * https://developer.mozilla.org/en-US/docs/Glossary/Inline-level_content

  Given HTML like this:

  ```heex
    <section><h1>   <b>{@user.name}</b></h1></section>
  ```

  It will be formatted as:

  ```heex
  <section>
    <h1><b>{@user.name}</b></h1>
  </section>
  ```

  A block element will go to the next line, while inline elements will be kept in the current line
  as long as they fit within the configured line length.

  It will also keep inline elements in their own lines if you intentionally write them this way:

  ```heex
  <section>
    <h1>
      <b>{@user.name}</b>
    </h1>
  </section>
  ```

  This formatter will place all attributes on their own lines when they do not all fit in the
  current line. Therefore this:

  ```heex
  <section id="user-section-id" class="sm:focus:block flex w-full p-3" phx-click="send-event">
    <p>Hi</p>
  </section>
  ```

  Will be formatted to:

  ```heex
  <section
    id="user-section-id"
    class="sm:focus:block flex w-full p-3"
    phx-click="send-event"
  >
    <p>Hi</p>
  </section>
  ```

  This formatter **does not** format Elixir expressions with `do...end`.
  The content within it will be formatted accordingly though. Therefore, the given
  input:

  ```eex
  <%= live_redirect(
         to: "/my/path",
    class: "my class"
  ) do %>
          My Link
  <% end %>
  ```

  Will be formatted to

  ```eex
  <%= live_redirect(
         to: "/my/path",
    class: "my class"
  ) do %>
    My Link
  <% end %>
  ```

  Note that only the text `My Link` has been formatted.

  ### Intentional new lines

  The formatter will keep intentional new lines. However, the formatter will
  always keep a maximum of one line break in case you have multiple ones:

  ```heex
  <p>
    text


    text
  </p>
  ```

  Will be formatted to:

  ```heex
  <p>
    text

    text
  </p>
  ```

  ### Inline elements

  We don't format inline elements when there is a text without whitespace before
  or after the element. Otherwise it would compromise what is rendered adding
  an extra whitespace.

  The formatter will consider these tags as inline elements:

  - `<a>`
  - `<abbr>`
  - `<acronym>`
  - `<audio>`
  - `<b>`
  - `<bdi>`
  - `<bdo>`
  - `<big>`
  - `<br>`
  - `<button>`
  - `<canvas>`
  - `<cite>`
  - `<code>`
  - `<data>`
  - `<datalist>`
  - `<del>`
  - `<dfn>`
  - `<em>`
  - `<embed>`
  - `<i>`
  - `<iframe>`
  - `<img>`
  - `<input>`
  - `<ins>`
  - `<kbd>`
  - `<label>`
  - `<map>`
  - `<mark>`
  - `<meter>`
  - `<noscript>`
  - `<object>`
  - `<output>`
  - `<picture>`
  - `<progress>`
  - `<q>`
  - `<ruby>`
  - `<s>`
  - `<samp>`
  - `<select>`
  - `<slot>`
  - `<small>`
  - `<span>`
  - `<strong>`
  - `<sub>`
  - `<sup>`
  - `<svg>`
  - `<template>`
  - `<textarea>`
  - `<time>`
  - `<u>`
  - `<tt>`
  - `<var>`
  - `<video>`
  - `<wbr>`
  - Tags/components that match the `:inline_matcher` option.

  All other tags are considered block elements.

  ## Skip formatting

  In case you don't want part of your HTML to be automatically formatted.
  You can use the special `phx-no-format` attribute so that the formatter will
  skip the element block. Note that this attribute will not be rendered.

  Therefore:

  ```heex
  <.textarea phx-no-format>My content</.textarea>
  ```

  Will be kept as is your code editor, but rendered as:

  ```heex
  <textarea>My content</textarea>
  ```
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Phoenix.LiveView.TagEngine.Tokenizer

  defguard is_tag_open(tag_type)
           when tag_type in [:slot, :remote_component, :local_component, :tag]

  def build_tokenize(source) do
    newlines = :binary.matches(source, ["\r\n", "\n"])

    case tokenize(source) do
      {:error, _line, _column, _message} = error -> error
      tokens -> to_tree(tokens, [], [], %{source: {source, newlines}})
    end
  end

  @doc """
  The line and column each element of `source` opens at, in the order `Tree.parse/1` makes nodes of
  them.

  An element inside an EEx block is not a node of its own, the block is read as one, and nor is one
  inside an element that keeps its content as written (a `<textarea>`, a `<title>`). Those are left
  out, so the list lines up one to one with the tag, component and slot nodes of the parsed tree.
  The column is the one of the `<`, counted from 1, as the tokenizer's own errors count it.

  An empty list for a source the tokenizer cannot read at all, such as an EEx tag left open.
  """
  @spec element_positions(String.t()) :: [{pos_integer(), pos_integer()}]
  def element_positions(source) when is_binary(source) do
    case tokenize(source) do
      {:error, _line, _column, _message} ->
        []

      tokens ->
        {_depth, _open, positions} = Enum.reduce(tokens, {0, [], []}, &position/2)
        Enum.reverse(positions)
    end
  end

  # `depth` counts the EEx blocks open, and `open` holds, for each element open, whether it keeps
  # its content as written.
  defp position({:eex, :start_expr, _expr, _meta}, {depth, open, found}),
    do: {depth + 1, open, found}

  defp position({:eex, :end_expr, _expr, _meta}, {depth, open, found}),
    do: {depth - 1, open, found}

  defp position({type, _name, attrs, meta}, {depth, open, found}) when is_tag_open(type) do
    found = if depth > 0 or true in open, do: found, else: [{meta.line, meta.column} | found]

    case meta do
      %{closing: _} -> {depth, open, found}
      _opening -> {depth, [keeps_content?(meta.tag_name, attrs) | open], found}
    end
  end

  defp position({:close, _type, _name, _meta}, {depth, [_element | open], found}),
    do: {depth, open, found}

  defp position(_token, state), do: state

  # Tokenize contents using EEx.tokenize and Phoenix.Live.Tokenizer respectively.
  #
  # The following content:
  #
  # "<section>\n  <p><%= user.name ></p>\n  <%= if true do %> <p>this</p><% else %><p>that</p><% end %>\n</section>\n"
  #
  # Will be tokenized as:
  #
  # [
  #   {:tag, "section", [], %{column: 1, line: 1}},
  #   {:text, "\n  ", %{column_end: 3, line_end: 2}},
  #   {:tag, "p", [], %{column: 3, line: 2}},
  #   {:eex_tag_render, "<%= user.name ></p>\n  <%= if true do %>", %{block?: true, column: 6, line: 1}},
  #   {:text, " ", %{column_end: 2, line_end: 1}},
  #   {:tag, "p", [], %{column: 2, line: 1}},
  #   {:text, "this", %{column_end: 12, line_end: 1}},
  #   {::close, :tag, "p", %{column: 12, line: 1}},
  #   {:eex_tag, "<% else %>", %{block?: false, column: 35, line: 2}},
  #   {:tag, "p", [], %{column: 1, line: 1}},
  #   {:text, "that", %{column_end: 14, line_end: 1}},
  #   {::close, :tag, "p", %{column: 14, line: 1}},
  #   {:eex_tag, "<% end %>", %{block?: false, column: 62, line: 2}},
  #   {:text, "\n", %{column_end: 1, line_end: 2}},
  #   {::close, :tag, "section", %{column: 1, line: 2}}
  # ]
  #
  @eex_expr [:start_expr, :expr, :end_expr, :middle_expr]

  # An EEx tag left open is reported at its line and column, with the first line of EEx's message
  # ("expected closing '%>' for EEx expression") and without the source excerpt under it.
  #
  # Phoenix's tokenizer hands back a `{context, braces}` continuation: the context is `:text`,
  # `:style`, `:script` or `{:comment, line, column}`, so a `<style>`, a `<script>` or a comment left
  # open in one EEx text chunk carries on into the next. `Tokenizer.finalize/5` drops a leading or
  # trailing text token that holds only HTML whitespace (`Tokenizer.trim_leading/1`, as
  # `Phoenix.LiveView.HTMLFormatter` does), so a non-breaking space stays.
  defp tokenize(source) do
    case EEx.tokenize(source) do
      {:ok, eex_nodes} ->
        {tokens, cont} =
          Enum.reduce(eex_nodes, {[], {:text, :enabled}}, &do_tokenize(&1, &2, source))

        Tokenizer.finalize(tokens, "nofile", cont, source, &Tokenizer.trim_leading/1)

      {:error, message, %{line: line, column: column}} ->
        {:error, line, column, first_line(message)}
    end
  end

  defp first_line(message), do: message |> String.split("\n", parts: 2) |> hd()

  defp do_tokenize({:text, text, meta}, {tokens, cont}, source) do
    text = List.to_string(text)
    meta = [line: meta.line, column: meta.column]
    state = Tokenizer.init(0, "nofile", source, Phoenix.LiveView.HTMLEngine)
    {read, cont} = Tokenizer.tokenize(text, meta, [], cont, state)
    {Enum.flat_map(read, &comment_tokens/1) ++ tokens, cont}
  end

  defp do_tokenize({:comment, text, meta}, {tokens, cont}, _contents) do
    {[{:eex_comment, List.to_string(text), meta} | tokens], cont}
  end

  defp do_tokenize({type, opt, expr, %{column: column, line: line}}, {tokens, cont}, _contents)
       when type in @eex_expr do
    meta = %{opt: opt, line: line, column: column}
    {[{:eex, type, expr |> List.to_string() |> String.trim(), meta} | tokens], cont}
  end

  defp do_tokenize(_node, acc, _contents) do
    acc
  end

  # Phoenix's tokenizer reads an HTML comment in its text state and carries on, so the text written
  # before a `<!--` and after its `-->` comes back in the same token as the comment, marked with a
  # `:comment_start` / `:comment_end` context. `Phoenix.LiveView.HTMLFormatter` prints that run as
  # it was written; a tree wraps a comment node in its own `<!--` … `-->`, and wrote the words beside
  # it back inside the comment.
  #
  # So a token Phoenix marks as holding a comment is read again through the states it was read in:
  # text, comment and doctype. `<!--` opens a comment, `-->` closes it, and each run of text and
  # each comment becomes its own token, newest first like the rest. A comment keeps Phoenix's
  # markers: `[:comment_start, :comment_end]` when it is whole, `[:comment_start]` up to an EEx tag
  # written inside it, `[:comment_end]` from the last one on. Text beside it carries no context.
  defp comment_tokens({:text, text, %{context: [:comment_end | _]}}),
    do: in_comment(text, [], [], [])

  defp comment_tokens({:text, text, %{context: [:comment_start | _]}}),
    do: in_text(text, [], [])

  defp comment_tokens(token), do: [token]

  defp in_text("<!--" <> rest, buffer, acc),
    do: in_comment(rest, ["<!--"], text_token(buffer, [], acc), [:comment_start])

  defp in_text("<!doctype" <> rest, buffer, acc),
    do: in_doctype(rest, ["<!doctype" | buffer], acc)

  defp in_text("<!DOCTYPE" <> rest, buffer, acc),
    do: in_doctype(rest, ["<!DOCTYPE" | buffer], acc)

  defp in_text(<<c, rest::binary>>, buffer, acc), do: in_text(rest, [c | buffer], acc)
  defp in_text(<<>>, buffer, acc), do: text_token(buffer, [], acc)

  defp in_doctype(">" <> rest, buffer, acc), do: in_text(rest, [?> | buffer], acc)
  defp in_doctype(<<c, rest::binary>>, buffer, acc), do: in_doctype(rest, [c | buffer], acc)
  defp in_doctype(<<>>, buffer, acc), do: text_token(buffer, [], acc)

  defp in_comment("-->" <> rest, buffer, acc, context),
    do: in_text(rest, [], text_token(["-->" | buffer], context ++ [:comment_end], acc))

  defp in_comment(<<c, rest::binary>>, buffer, acc, context),
    do: in_comment(rest, [c | buffer], acc, context)

  defp in_comment(<<>>, buffer, acc, context), do: text_token(buffer, context, acc)

  defp text_token([], _context, acc), do: acc

  defp text_token(buffer, context, acc) do
    meta = if context == [], do: %{}, else: %{context: context}
    [{:text, buffer |> Enum.reverse() |> IO.iodata_to_binary(), meta} | acc]
  end

  # Build an HTML Tree according to the tokens from the EEx and HTML tokenizers.
  #
  # This is a recursive algorithm that will build an HTML tree from a flat list of
  # tokens. For instance, given this input:
  #
  # [
  #   {:tag, "div", [], %{column: 1, line: 1}},
  #   {:tag, "h1", [], %{column: 6, line: 1}},
  #   {:text, "Hello", %{column_end: 15, line_end: 1}},
  #   {::close, :tag, "h1", %{column: 15, line: 1}},
  #   {::close, :tag, "div", %{column: 20, line: 1}},
  #   {:tag, "div", [], %{column: 1, line: 2}},
  #   {:tag, "h1", [], %{column: 6, line: 2}},
  #   {:text, "World", %{column_end: 15, line_end: 2}},
  #   {::close, :tag, "h1", %{column: 15, line: 2}},
  #   {::close, :tag, "div", %{column: 20, line: 2}}
  # ]
  #
  # The output will be:
  #
  # [
  #   {:tag_block, "div", [], [{:tag_block, "h1", [], [text: "Hello"]}]},
  #   {:tag_block, "div", [], [{:tag_block, "h1", [], [text: "World"]}]}
  # ]
  #
  # Note that a `tag_block` has been created so that its fourth argument is a list of
  # its nested content.
  #
  # ### How does this algorithm work?
  #
  # As this is a recursive algorithm, it starts with an empty buffer and an empty
  # stack. The buffer will be accumulated until it finds a `{:tag, ..., ...}`.
  #
  # As soon as the `tag_open` arrives, a new buffer will be started and we move
  # the previous buffer to the stack along with the `tag_open`:
  #
  #   ```
  #   defp build([{:tag, name, attrs, _meta} | tokens], buffer, stack) do
  #     build(tokens, [], [{name, attrs, buffer} | stack])
  #   end
  #   ```
  #
  # Then, we start to populate the buffer again until a `{::close, :tag, ...} arrives:
  #
  #   ```
  #   defp build([{::close, :tag, name, _meta} | tokens], buffer, [{name, attrs, upper_buffer} | stack]) do
  #     build(tokens, [{:tag_block, name, attrs, Enum.reverse(buffer)} | upper_buffer], stack)
  #   end
  #   ```
  #
  # In the snippet above, we build the `tag_block` with the accumulated buffer,
  # putting the buffer accumulated before the tag open (upper_buffer) on top.
  #
  # We apply the same logic for `eex` expressions but, instead of `tag_open` and
  # `tag_close`, eex expressions use `start_expr`, `middle_expr` and `end_expr`.
  # The only real difference is that also need to handle `middle_buffer`.
  #
  # So given this eex input:
  #
  # ```elixir
  # [
  #   {:eex, :start_expr, "if true do", %{column: 0, line: 0, opt: '='}},
  #   {:text, "\n  ", %{column_end: 3, line_end: 2}},
  #   {:eex, :expr, "\"Hello\"", %{column: 3, line: 1, opt: '='}},
  #   {:text, "\n", %{column_end: 1, line_end: 2}},
  #   {:eex, :middle_expr, "else", %{column: 1, line: 2, opt: []}},
  #   {:text, "\n  ", %{column_end: 3, line_end: 2}},
  #   {:eex, :expr, "\"World\"", %{column: 3, line: 3, opt: '='}},
  #   {:text, "\n", %{column_end: 1, line_end: 2}},
  #   {:eex, :end_expr, "end", %{column: 1, line: 4, opt: []}}
  # ]
  # ```
  #
  # The output will be:
  #
  # ```elixir
  # [
  #   {:eex_block, "if true do",
  #    [
  #      {[{:eex, "\"Hello\"", %{column: 3, line: 1, opt: '='}}], "else"},
  #      {[{:eex, "\"World\"", %{column: 3, line: 3, opt: '='}}], "end"}
  #    ]}
  # ]
  # ```
  defp to_tree([], buffer, [], _opts) do
    {:ok, Enum.reverse(buffer)}
  end

  # An EEx block left open is named as the author wrote its opening tag, `<% if true do %>`.
  defp to_tree([], _buffer, [{:eex_block, expr, meta, _upper_buffer} | _], _opts),
    do: open_block(expr, meta)

  defp to_tree([], _buffer, [{:eex_block, expr, meta, _upper_buffer, _middle} | _], _opts),
    do: open_block(expr, meta)

  defp to_tree([], _buffer, [{name, _, %{line: line, column: column}, _} | _], _opts) do
    message = gettext("end of template reached without closing tag for <{$name}>", name: name)
    {:error, line, column, message}
  end

  defp to_tree([{:text, text, %{context: [:comment_start]}} | tokens], buffer, stack, opts) do
    to_tree(tokens, [], [{:comment, text, buffer} | stack], opts)
  end

  defp to_tree(
         [{:text, text, %{context: [:comment_end | _rest]}} | tokens],
         buffer,
         [{:comment, start_text, upper_buffer} | stack],
         opts
       ) do
    meta = %{
      newlines_before_text: count_newlines_before_text(text),
      newlines_after_text: count_newlines_after_text(text)
    }

    buffer = Enum.reverse([{:text, String.trim_trailing(text), meta} | buffer])
    text = {:text, String.trim_leading(start_text), %{}}
    to_tree(tokens, [{:html_comment, [text | buffer]} | upper_buffer], stack, opts)
  end

  defp to_tree(
         [{:text, text, %{context: [:comment_start, :comment_end]}} | tokens],
         buffer,
         stack,
         opts
       ) do
    meta = %{
      newlines_before_text: count_newlines_before_text(text),
      newlines_after_text: count_newlines_after_text(text)
    }

    to_tree(tokens, [{:html_comment, [{:text, String.trim(text), meta}]} | buffer], stack, opts)
  end

  defp to_tree([{:text, text, _meta} | tokens], buffer, stack, opts) do
    buffer = may_set_preserve_on_block(buffer, text)

    meta = %{
      newlines_before_text: count_newlines_before_text(text),
      newlines_after_text: count_newlines_after_text(text)
    }

    to_tree(tokens, [{:text, text, meta} | buffer], stack, opts)
  end

  defp to_tree([{:body_expr, value, meta} | tokens], buffer, stack, opts) do
    buffer = set_preserve_on_block(buffer)
    to_tree(tokens, [{:body_expr, value, meta} | buffer], stack, opts)
  end

  defp to_tree([{type, _name, attrs, %{closing: _} = meta} | tokens], buffer, stack, opts)
       when is_tag_open(type) do
    to_tree(tokens, [{:tag_self_close, meta.tag_name, attrs} | buffer], stack, opts)
  end

  defp to_tree([{type, _name, attrs, meta} | tokens], buffer, stack, opts)
       when is_tag_open(type) do
    to_tree(tokens, [], [{meta.tag_name, attrs, meta, buffer} | stack], opts)
  end

  # A closing tag that does not close the element open where it stands: the `</span>` in
  # `<div></span></div>` is refused there, and is not taken as the `<div>`'s. A `</script>` and a
  # `</style>` carry no `tag_name`: Phoenix's tokenizer reads their content up to their own one.
  defp to_tree(
         [{:close, _type, _name, %{tag_name: closing} = meta} | _tokens],
         _buffer,
         [{tag_name, _attrs, _open_meta, _upper_buffer} | _stack],
         _opts
       )
       when is_binary(tag_name) and closing != tag_name do
    message = gettext("</{$name}> does not close <{$open}>", name: closing, open: tag_name)
    {:error, meta.line, meta.column, message}
  end

  defp to_tree(
         [{:close, _type, _name, close_meta} | tokens],
         reversed_buffer,
         [{tag_name, attrs, open_meta, upper_buffer} | stack],
         opts
       )
       when is_binary(tag_name) do
    {mode, block} =
      cond do
        # A `<textarea>`'s and a `<title>`'s content is text: a browser reads everything up to the
        # closing tag as it is written, a `<b>` included. Phoenix's tokenizer reads a `<script>` and
        # a `<style>` that way itself, but these two as markup, so their content is taken from the
        # source as one text token.
        keeps_content?(tag_name, attrs) ->
          {:preserve, [whole_text(opts, open_meta, close_meta)]}

        # A `<pre>` keeps its whitespace and its elements: `<pre><code>…</code></pre>` is how a code
        # block is written. Its text tokens already carry every space and newline as written, so its
        # children are read like any other element's.
        tag_name == "pre" ->
          {:preserve, Enum.reverse(reversed_buffer)}

        true ->
          {:normal, Enum.reverse(reversed_buffer)}
      end

    tag_block = {:tag_block, tag_name, attrs, block, %{mode: mode}}
    to_tree(tokens, [tag_block | upper_buffer], stack, opts)
  end

  # A closing tag with no open tag to close, at the top of the template or directly inside an EEx
  # block. One that closes the element the block was opened in, as the `</div>` of
  # `<div><% if true do %><p>a</p></div>` does, means the block is the one left open.
  defp to_tree([{:close, _type, _name, meta} | _tokens], _buffer, stack, _opts) do
    case open_block_in(stack, meta.tag_name) do
      {expr, block_meta} ->
        open_block(expr, block_meta)

      nil ->
        message = gettext("unmatched closing tag </{$name}>", name: meta.tag_name)
        {:error, meta.line, meta.column, message}
    end
  end

  # handle eex

  defp to_tree([{:eex_comment, text, _meta} | tokens], buffer, stack, opts) do
    to_tree(tokens, [{:eex_comment, text} | buffer], stack, opts)
  end

  defp to_tree([{:eex, :start_expr, expr, meta} | tokens], buffer, stack, opts) do
    to_tree(tokens, [], [{:eex_block, expr, meta, buffer} | stack], opts)
  end

  defp to_tree(
         [{:eex, :middle_expr, middle_expr, _meta} | tokens],
         buffer,
         [{:eex_block, expr, meta, upper_buffer, middle_buffer} | stack],
         opts
       ) do
    middle_buffer = [{Enum.reverse(buffer), middle_expr} | middle_buffer]
    to_tree(tokens, [], [{:eex_block, expr, meta, upper_buffer, middle_buffer} | stack], opts)
  end

  defp to_tree(
         [{:eex, :middle_expr, middle_expr, _meta} | tokens],
         buffer,
         [{:eex_block, expr, meta, upper_buffer} | stack],
         opts
       ) do
    middle_buffer = [{Enum.reverse(buffer), middle_expr}]
    to_tree(tokens, [], [{:eex_block, expr, meta, upper_buffer, middle_buffer} | stack], opts)
  end

  defp to_tree(
         [{:eex, :end_expr, end_expr, _meta} | tokens],
         buffer,
         [{:eex_block, expr, meta, upper_buffer, middle_buffer} | stack],
         opts
       ) do
    block = Enum.reverse([{Enum.reverse(buffer), end_expr} | middle_buffer])
    to_tree(tokens, [{:eex_block, expr, block, meta} | upper_buffer], stack, opts)
  end

  defp to_tree(
         [{:eex, :end_expr, end_expr, _meta} | tokens],
         buffer,
         [{:eex_block, expr, meta, upper_buffer} | stack],
         opts
       ) do
    block = [{Enum.reverse(buffer), end_expr}]
    to_tree(tokens, [{:eex_block, expr, block, meta} | upper_buffer], stack, opts)
  end

  defp to_tree([{:eex, _type, expr, meta} | tokens], buffer, stack, opts) do
    buffer = set_preserve_on_block(buffer)
    to_tree(tokens, [{:eex, expr, meta} | buffer], stack, opts)
  end

  # -- HELPERS

  defp open_block(expr, %{line: line, column: column, opt: opt}) do
    message = gettext("{$tag} has no <% end %>", tag: "<%#{opt} #{expr} %>")
    {:error, line, column, message}
  end

  # The EEx block on top of `stack`, when `name` is the element it was opened in: the first tag
  # under the blocks open on top of the stack.
  defp open_block_in([block | stack], name)
       when elem(block, 0) == :eex_block and is_binary(name) do
    if enclosing_tag(stack) == name, do: {elem(block, 1), elem(block, 2)}
  end

  defp open_block_in(_stack, _name), do: nil

  defp enclosing_tag([{tag_name, _attrs, _meta, _buffer} | _stack]) when is_binary(tag_name),
    do: tag_name

  defp enclosing_tag([_eex_block | stack]), do: enclosing_tag(stack)
  defp enclosing_tag([]), do: nil

  defp count_newlines_before_text(binary),
    do: count_newlines_until_text(binary, 0, 0, 1)

  defp count_newlines_after_text(binary),
    do: count_newlines_until_text(binary, 0, byte_size(binary) - 1, -1)

  defp count_newlines_until_text(binary, counter, pos, _inc)
       when pos < 0 or pos >= byte_size(binary),
       do: counter

  defp count_newlines_until_text(binary, counter, pos, inc) do
    case :binary.at(binary, pos) do
      char when char in [?\s, ?\t] -> count_newlines_until_text(binary, counter, pos + inc, inc)
      ?\n -> count_newlines_until_text(binary, counter + 1, pos + inc, inc)
      _ -> counter
    end
  end

  # In case the closing tag is immediatelly followed by non whitespace text,
  # we want to set mode as preserve.
  defp may_set_preserve_on_block([{:tag_block, name, attrs, block, meta} | list], text) do
    mode =
      if String.trim_leading(text) != "" and :binary.first(text) not in ~c"\s\t\n\r" do
        :preserve
      else
        meta.mode
      end

    [{:tag_block, name, attrs, block, %{meta | mode: mode}} | list]
  end

  defp may_set_preserve_on_block(buffer, _text), do: buffer

  # Set preserve on block when it is immediately followed by interpolation.
  defp set_preserve_on_block([{:tag_block, name, attrs, block, meta} | list]) do
    [{:tag_block, name, attrs, block, %{meta | mode: :preserve}} | list]
  end

  defp set_preserve_on_block(buffer), do: buffer

  defp keeps_content?(tag_name, attrs),
    do: tag_name in ["textarea", "title"] or contains_special_attrs?(attrs)

  defp contains_special_attrs?(attrs) do
    Enum.any?(attrs, fn
      {"contenteditable", {:string, "false", _meta}, _} -> false
      {"contenteditable", _v, _} -> true
      {"phx-no-format", _v, _} -> true
      _ -> false
    end)
  end

  # An element's content as it is written in the source, as one text token.
  defp whole_text(opts, open_meta, close_meta) do
    content =
      content_from_source(opts.source, open_meta.inner_location, close_meta.inner_location)

    {:text, content, %{newlines_before_text: 0, newlines_after_text: 0}}
  end

  defp content_from_source(
         {source, newlines},
         {line_start, column_start},
         {line_end, column_end}
       ) do
    lines = Enum.slice([{0, 0} | newlines], (line_start - 1)..(line_end - 1))
    [first_line | _] = lines
    [last_line | _] = Enum.reverse(lines)

    offset_start = line_byte_offset(source, first_line, column_start)
    offset_end = line_byte_offset(source, last_line, column_end)

    binary_part(source, offset_start, offset_end - offset_start)
  end

  defp line_byte_offset(source, {line_before, line_size}, column) do
    line_offset = line_before + line_size

    line_extra =
      source
      |> binary_part(line_offset, byte_size(source) - line_offset)
      |> String.slice(0, column - 1)
      |> byte_size()

    line_offset + line_extra
  end
end
