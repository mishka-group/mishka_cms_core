# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Authoring.TreeTest do
  @moduledoc """
  The editor's model contract: a template parsed into a node tree and serialized back must be a
  fixed point, and must still contain what it started with.

  This is the suite that has to stay green forever. The React editor's save path corrupted every
  loaded page precisely because nothing here existed — its serializer understood one of the two
  record shapes it had invented, and the other degraded to `<div class="element-…">`. A fidelity
  assertion alongside the stability one is what stops "stable" from quietly meaning "stably empty".
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaCmsCore.Runtime.Authoring.CodeCheck
  alias MishkaCmsCore.Runtime.Authoring.HtmlTokenizer
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer

  # `Tree.parse/1` with the bidi isolates the refusal's message carries taken out of it.
  defp parsed(heex) do
    case Tree.parse(heex) do
      {:error, %{message: message} = refusal} -> {:error, %{refusal | message: unmarked(message)}}
      other -> other
    end
  end

  defp round_trip(heex) do
    heex |> Tree.parse!() |> Serializer.serialize()
  end

  defp assert_fixed_point(heex) do
    once = round_trip(heex)
    twice = round_trip(once)

    assert once == twice, """
    serialize(parse(x)) is not a fixed point.
      first:  #{inspect(once)}
      second: #{inspect(twice)}
    """

    once
  end

  defp assert_round_trip(heex, must_contain) do
    out = assert_fixed_point(heex)

    for fragment <- must_contain do
      assert out =~ fragment, "expected #{inspect(out)} to contain #{inspect(fragment)}"
    end

    out
  end

  # Serializes back to the very bytes it was read from, and those bytes parse to the same tree.
  defp assert_exact_round_trip(heex) do
    tree = Tree.parse!(heex)
    out = Serializer.serialize(tree)

    assert out == heex
    assert shape(Tree.parse!(out)) == shape(tree)
    tree
  end

  defp shape(tree), do: Enum.map(tree.roots, &shape(tree, &1))

  defp shape(tree, id) do
    node = Tree.get(tree, id)
    {node.kind, node.tag, node.attrs, node.text, Enum.map(node.children, &shape(tree, &1))}
  end

  defp kinds(tree), do: tree |> Tree.walk() |> Enum.map(&{&1.kind, &1.tag || &1.text})

  describe "parse/1 — the corpus round-trips" do
    test "plain nested HTML" do
      assert_round_trip(~s(<div class="wrap"><p>Hello</p></div>), [
        ~s(<div class="wrap">),
        "<p>Hello</p>"
      ])
    end

    test "multiple roots" do
      tree = Tree.parse!(~s(<div>a</div><span>b</span>))
      assert length(tree.roots) == 2
      assert_round_trip(~s(<div>a</div><span>b</span>), ["<div>a</div>", "<span>b</span>"])
    end

    test "deep nesting" do
      heex = ~s(<div><div><div><div><div><em>deep</em></div></div></div></div></div>)
      assert_round_trip(heex, ["<em>deep</em>"])
    end

    test "local component with named slot" do
      assert_round_trip(~s(<.card title="T"><:header>H</:header>body</.card>), [
        "<.card",
        ~s(title="T"),
        "<:header>H</:header>",
        "</.card>"
      ])
    end

    test "remote component" do
      assert_round_trip(~s(<MyApp.Components.hero title="T" />), ["<MyApp.Components.hero"])
    end

    test "self-closing and void elements" do
      assert_round_trip(~s(<img src="a.png"><br><input type="text" required>), [
        "<img",
        "<br",
        "required"
      ])
    end

    test "inline eex, both markers" do
      assert_round_trip(~s(<%= @a %><% x = 1 %>), ["<%= @a %>", "<% x = 1 %>"])
    end

    test "body expression keeps curly form" do
      assert_round_trip(~s(<div id={@id}>{@name}</div>), ["id={@id}", "{@name}"])
    end

    test "html and eex comments" do
      out =
        assert_round_trip(~s(<!-- note --><%!-- hidden --%>), [
          "<!-- note -->",
          "<%!-- hidden --%>"
        ])

      refute out =~ "<!--<!--"
    end

    test "preserve mode keeps pre content verbatim" do
      assert_round_trip(~s(<pre>  keep   me  </pre>), ["  keep   me  "])
    end

    # `<pre><code>…</code></pre>` is how a code block is written. Read as one run of source, the
    # `<code>` came back as text in the tree, nothing an editor could select or style.
    test "a pre keeps the elements in it through parse, serialize and parse" do
      heex = ~s(<pre><code>x</code></pre>)
      {:ok, saved} = heex |> Tree.parse!() |> Serializer.to_heex()

      assert String.trim(saved) == heex

      assert [{:tag, "pre"}, {:tag, "code"}, {:text, "x"}] =
               saved |> Tree.parse!() |> Tree.walk() |> Enum.map(&{&1.kind, &1.tag || &1.text})
    end

    test "with every space and newline where it was written" do
      heex = "<pre>  line one\n\n    <code class=\"x\">{@two}</code>  \n<b> three </b></pre>"
      tree = Tree.parse!(heex)

      assert Serializer.serialize(tree) == heex
      assert {:ok, ^heex <> "\n"} = Serializer.to_heex(tree)
      assert assert_fixed_point(heex) == heex

      assert Enum.map(Tree.walk(tree), &{&1.kind, &1.tag}) == [
               {:tag, "pre"},
               {:text, nil},
               {:tag, "code"},
               {:eex, nil},
               {:text, nil},
               {:tag, "b"},
               {:text, nil}
             ]
    end

    # A `<pre>` that held a comment used to be read whole, as one run of text, because the comment
    # came in one token with the words beside it. It reads its children like any other `<pre>`.
    test "a pre that holds a comment reads its children, every space where it was written" do
      heex = "<pre>  a <!-- note -->\n  <code>b</code>  </pre>"
      tree = assert_exact_round_trip(heex)

      assert {:ok, ^heex <> "\n"} = Serializer.to_heex(tree)

      assert kinds(tree) == [
               {:tag, "pre"},
               {:text, "  a "},
               {:html_comment, " note "},
               {:text, "\n  "},
               {:tag, "code"},
               {:text, "b"},
               {:text, "  "}
             ]
    end

    test "phx-no-format is preserved" do
      assert_round_trip(~s(<div phx-no-format>a   b</div>), ["phx-no-format", "a   b"])
    end

    test "html entities survive" do
      assert_round_trip(~s(<p>a &amp; b &lt; c</p>), ["&amp;", "&lt;"])
    end

    test "whitespace between inline elements is kept" do
      out = assert_fixed_point(~s(<b>a</b> <i>b</i>))
      assert out == ~s(<b>a</b> <i>b</i>)
    end

    test "an unknown component is kept, not dropped" do
      assert_round_trip(~s(<.totally_unknown_thing x="1" />), ["<.totally_unknown_thing"])
    end
  end

  # The tree keeps no positions, so the tokenizer lists where each element opens, in the tree's order:
  # a tag, a void or self-closing one and a component each count, and what the tree does not make a
  # node of does not (an EEx block's inside, a `<textarea>`'s content).
  describe "HtmlTokenizer.element_positions/1" do
    test "lists the line and column of every element the tree has a node for" do
      source = """
      <div>
        <br><.icon name="x" />
        <%= if @on do %><i>a</i><% end %>
        <textarea><b>x</b></textarea>
        <.card><:item>b</:item></.card>
      </div>
      """

      positions = HtmlTokenizer.element_positions(source)
      tree = Tree.parse!(source)
      elements = Enum.filter(Tree.walk(tree), &(&1.kind in [:tag, :component, :slot]))

      assert Enum.map(elements, & &1.tag) ==
               ["div", "br", ".icon", "textarea", ".card", ":item"]

      assert positions == [{1, 1}, {2, 3}, {2, 7}, {4, 3}, {5, 3}, {5, 10}]
    end

    test "is empty for markup the tokenizer cannot read" do
      assert HtmlTokenizer.element_positions("<div><%= foo") == []
    end
  end

  # Phoenix's tokenizer hands the text before a `<!--` and after its `-->` over in the same token as
  # the comment, and the tree wrote that text back inside the comment: `<div>a <!-- c --></div>`
  # came back as `<div><!--a <!-- c --></div>`, and `<div><!-- c --> b</div>` as
  # `<div><!-- c --> b--></div>`, which showed "b-->" on the page.
  describe "parse/1 — an HTML comment and the text beside it" do
    test "the tokenizer gives the text and the comment a token each" do
      assert {:ok,
              [{:text, "a ", _}, {:html_comment, [{:text, "<!-- c -->", _}]}, {:text, " b", _}]} =
               HtmlTokenizer.build_tokenize("a <!-- c --> b")
    end

    test "text before a comment" do
      tree = assert_exact_round_trip("<div>a <!-- c --></div>")
      assert kinds(tree) == [{:tag, "div"}, {:text, "a "}, {:html_comment, " c "}]
    end

    test "text after a comment" do
      tree = assert_exact_round_trip("<div><!-- c --> b</div>")
      assert kinds(tree) == [{:tag, "div"}, {:html_comment, " c "}, {:text, " b"}]
    end

    test "text on both sides" do
      tree = assert_exact_round_trip("<div>a <!-- c --> b</div>")
      assert kinds(tree) == [{:tag, "div"}, {:text, "a "}, {:html_comment, " c "}, {:text, " b"}]
    end

    test "a comment alone" do
      assert kinds(assert_exact_round_trip("<!-- c -->")) == [{:html_comment, " c "}]

      assert kinds(assert_exact_round_trip("<div><!-- c --></div>")) ==
               [{:tag, "div"}, {:html_comment, " c "}]
    end

    test "two comments in a row" do
      tree = assert_exact_round_trip("<div><!-- a --><!-- b --></div>")
      assert kinds(tree) == [{:tag, "div"}, {:html_comment, " a "}, {:html_comment, " b "}]
    end

    test "a comment with -- or < inside" do
      tree = assert_exact_round_trip("<div>x <!-- a -- b < c <!-- d --> y</div>")

      assert kinds(tree) == [
               {:tag, "div"},
               {:text, "x "},
               {:html_comment, " a -- b < c <!-- d "},
               {:text, " y"}
             ]
    end

    test "an empty comment and a blank one" do
      assert kinds(assert_exact_round_trip("<!---->")) == [{:html_comment, ""}]
      assert kinds(assert_exact_round_trip("<!-- -->")) == [{:html_comment, " "}]

      assert kinds(assert_exact_round_trip("a<!---->b")) == [
               {:text, "a"},
               {:html_comment, ""},
               {:text, "b"}
             ]
    end

    test "a comment at the start and at the end of the document" do
      tree = assert_exact_round_trip("<!-- top --><div>a</div><!-- bottom -->")

      assert kinds(tree) == [
               {:html_comment, " top "},
               {:tag, "div"},
               {:text, "a"},
               {:html_comment, " bottom "}
             ]
    end

    test "a comment in a p beside inline elements" do
      tree = assert_exact_round_trip("<p>a <b>b</b> <!-- c --> <i>d</i> e</p>")

      assert kinds(tree) == [
               {:tag, "p"},
               {:text, "a "},
               {:tag, "b"},
               {:text, "b"},
               {:text, " "},
               {:html_comment, " c "},
               {:text, " "},
               {:tag, "i"},
               {:text, "d"},
               {:text, " e"}
             ]
    end

    test "a comment over several lines keeps the lines around it" do
      heex = "<div>\n  <!--\n    one\n    two\n  -->\n  <p>x</p>\n</div>"
      tree = assert_exact_round_trip(heex)

      assert {:ok, ^heex <> "\n"} = Serializer.to_heex(tree)

      assert [{:tag, "div"}, {:text, "\n  "}, {:html_comment, "\n    one\n    two\n  "} | _] =
               kinds(tree)
    end

    test "a comment beside an expression in either form" do
      tree = assert_exact_round_trip("<p>{@x} <!-- c --> {@y}</p>")

      assert kinds(tree) == [
               {:tag, "p"},
               {:eex, "@x"},
               {:text, " "},
               {:html_comment, " c "},
               {:text, " "},
               {:eex, "@y"}
             ]

      tree = assert_exact_round_trip("<p><%= @x %><!-- c --><%= @y %></p>")
      assert kinds(tree) == [{:tag, "p"}, {:eex, "@x"}, {:html_comment, " c "}, {:eex, "@y"}]
    end

    # EEx cuts the source at its tag, so a comment with one inside arrives in two halves. Each half
    # is still parted from the text beside it, and the tag goes back as written.
    test "a comment with an EEx tag inside" do
      tree = assert_exact_round_trip("<p>a <!-- <%= @x %> --> b <!-- c --> d</p>")

      assert kinds(tree) == [
               {:tag, "p"},
               {:text, "a "},
               {:html_comment, " <%= @x %> "},
               {:text, " b "},
               {:html_comment, " c "},
               {:text, " d"}
             ]
    end

    test "a braced expression inside a comment is part of the comment" do
      tree = assert_exact_round_trip("<p>a <!-- {@x} --> b</p>")
      assert kinds(tree) == [{:tag, "p"}, {:text, "a "}, {:html_comment, " {@x} "}, {:text, " b"}]
    end

    test "<!-- in an attribute, a script or after a doctype is read as Phoenix reads it" do
      tree =
        assert_exact_round_trip(~s(<div title="<!-- x -->">a</div><script><!-- y --></script>))

      assert kinds(tree) == [{:tag, "div"}, {:text, "a"}, {:tag, "script"}, {:text, "<!-- y -->"}]

      tree = assert_exact_round_trip("<!DOCTYPE html><!-- c --><p>a</p>")

      assert kinds(tree) == [
               {:text, "<!DOCTYPE html>"},
               {:html_comment, " c "},
               {:tag, "p"},
               {:text, "a"}
             ]
    end

    # What the editor holds: the comment is a comment node it folds, and the words beside it are a
    # text node it selects and edits on their own.
    test "the text beside a comment is edited without touching the comment" do
      tree = Tree.parse!("<div>a <!-- c --> b</div>")
      [_div, text, comment, _after] = Tree.walk(tree)

      assert Node.comment?(comment)
      refute Node.comment?(text)

      assert {:ok, edited} = Tree.set_text(tree, text.id, "changed ")
      assert Serializer.serialize(edited) == "<div>changed <!-- c --> b</div>"
    end
  end

  # A browser reads a `<title>`'s, a `<textarea>`'s, a `<script>`'s and a `<style>`'s content up to
  # the closing tag as text. The tokenizer read a `<title>`'s as markup, so `<title>Bad <b>title</b>
  # end</title>` held a `<b>` the canvas does not draw in a title: it showed "Bad  end", where the
  # published page shows the words and the tags as written.
  describe "parse/1 — a title, a textarea, a script and a style hold text" do
    test "a title holds one text node, its tags included" do
      tree = assert_exact_round_trip("<title>a <b>x</b> c</title>")
      assert kinds(tree) == [{:tag, "title"}, {:text, "a <b>x</b> c"}]
    end

    test "and so does a title with a comment or an expression in it" do
      assert kinds(assert_exact_round_trip("<title>a <!-- c --> b</title>")) ==
               [{:tag, "title"}, {:text, "a <!-- c --> b"}]

      assert kinds(assert_exact_round_trip("<title>{@page_title} - Site</title>")) ==
               [{:tag, "title"}, {:text, "{@page_title} - Site"}]
    end

    test "a textarea holds one text node" do
      tree = assert_exact_round_trip("<textarea>a <b>x</b> c</textarea>")
      assert kinds(tree) == [{:tag, "textarea"}, {:text, "a <b>x</b> c"}]
    end

    test "a script holds one text node" do
      tree = assert_exact_round_trip("<script>if (a < b) {}</script>")
      assert kinds(tree) == [{:tag, "script"}, {:text, "if (a < b) {}"}]
    end

    # The serializer gives a `<style>` the response's nonce unless it names one, so the one written
    # with its nonce comes back byte for byte.
    test "a style holds one text node" do
      tree = assert_exact_round_trip("<style nonce={@csp_nonce}>a > b { color: red }</style>")
      assert kinds(tree) == [{:tag, "style"}, {:text, "a > b { color: red }"}]

      tree = Tree.parse!("<style>a > b { color: red }</style>")
      assert kinds(tree) == [{:tag, "style"}, {:text, "a > b { color: red }"}]

      assert Serializer.serialize(tree) ==
               "<style nonce={csp_nonce()}>a > b { color: red }</style>"
    end
  end

  describe "parse/1 — eex blocks are atomic and byte-identical" do
    test "if/else block" do
      heex = ~s(<%= if @ok do %><b>y</b><% else %><i>n</i><% end %>)
      out = assert_fixed_point(heex)
      assert out == heex
    end

    test "for comprehension" do
      heex = ~s(<%= for p <- @posts do %><li>{p.title}</li><% end %>)
      out = assert_fixed_point(heex)
      assert out == heex
    end

    test "a block is one leaf node, its children are not model nodes" do
      tree = Tree.parse!(~s(<%= for p <- @posts do %><li>x</li><% end %>))

      assert [root_id] = tree.roots
      node = Tree.get(tree, root_id)
      assert node.kind == :eex_block
      assert node.children == []
      assert node.text == "for p <- @posts do"
      assert Tree.size(tree) == 1
    end

    test "a block nested inside markup round-trips" do
      heex = ~s(<ul><%= for p <- @posts do %><li>{p.t}</li><% end %></ul>)
      assert assert_fixed_point(heex) == heex
    end
  end

  describe "parse/1 — attribute fidelity" do
    test "string, expression, boolean and root attrs stay distinct" do
      tree = Tree.parse!(~s(<.btn label="Go" color={@c} disabled {@rest} />))
      node = Tree.get(tree, hd(tree.roots))

      assert node.attrs == [
               {"label", {:string, "Go"}},
               {"color", {:expr, "@c"}},
               {"disabled", :boolean},
               {:root, {:expr, "@rest"}}
             ]
    end

    test "attribute order is preserved" do
      out = round_trip(~s(<div z="1" a="2" m="3"></div>))
      assert out == ~s(<div z="1" a="2" m="3"></div>)
    end

    test "svg camelCase attributes are emitted verbatim" do
      assert_round_trip(~s(<svg viewBox="0 0 24 24" preserveAspectRatio="xMidYMid"></svg>), [
        ~s(viewBox="0 0 24 24"),
        ~s(preserveAspectRatio="xMidYMid")
      ])
    end

    test "an expression attribute is never flattened to a string" do
      tree = Tree.parse!(~s(<div class={@klass}></div>))
      node = Tree.get(tree, hd(tree.roots))

      assert Node.attr(node, "class") == {:expr, "@klass"}
      refute Node.attr(node, "class") == {:string, "{@klass}"}
    end
  end

  describe "parse/1 — bad paths" do
    test "an unclosed tag reports line and column" do
      assert parsed("<div><span></div>") ==
               {:error, %{line: 1, column: 12, message: "</div> does not close <span>"}}

      assert parsed("<div>\n  <span>") ==
               {:error,
                %{
                  line: 2,
                  column: 3,
                  message: "end of template reached without closing tag for <span>"
                }}
    end

    test "a < typed inside an opening tag is refused at that attribute" do
      assert {:error, %{line: 1, column: 13, message: message}} =
               Tree.parse(~s(<.component compone<nt_name="chelekom-navbar"></.component>))

      assert unmarked(message) ==
               "a tag is opened inside another tag; close the <.component> with > first"

      assert {:error, %{line: 2, column: 20, message: "a tag is opened" <> _}} =
               Tree.parse(~s(<div>\n  <img src="a.png" <br/>\n</div>))

      assert {:error, %{line: 1, column: 26}} =
               Tree.parse(~s(<%= if @x do %><p id="a" <b="1">x</p><% end %>))
    end

    test "a < in an attribute's value or expression still parses" do
      for heex <- [
            ~s(<.component name="chelekom-navbar" title="a < b"></.component>),
            ~s(<div :if={@a < 1} class={["x", @y < 2 && "z"]}></div>),
            ~s(<div {@rest} data-x="a<b"><input value={@v < 1} /></div>)
          ] do
        assert {:ok, %Tree{}} = Tree.parse(heex)
      end
    end

    test "an EEx tag left open reports its line, its column and EEx's own sentence" do
      assert parsed("<p>\n  hi <%= @x </p>") ==
               {:error,
                %{line: 2, column: 6, message: "expected closing '%>' for EEx expression"}}
    end

    test "a closing tag with nothing to close reports its line and column" do
      assert parsed("<div></div>\n</div>") ==
               {:error, %{line: 2, column: 1, message: "unmatched closing tag </div>"}}

      assert parsed("</p>") ==
               {:error, %{line: 1, column: 1, message: "unmatched closing tag </p>"}}

      assert parsed("<%= if @x do %></div><% end %>") ==
               {:error, %{line: 1, column: 16, message: "unmatched closing tag </div>"}}

      assert parsed("<.button>Go</.button></.button>") ==
               {:error, %{line: 1, column: 22, message: "unmatched closing tag </.button>"}}
    end

    test "a closing tag that does not close the open element is refused where it is written" do
      assert parsed("<div></span></div>") ==
               {:error, %{line: 1, column: 6, message: "</span> does not close <div>"}}

      assert parsed("<section>\n  <div>\n    <p>a</span>\n  </div>\n</section>") ==
               {:error, %{line: 3, column: 9, message: "</span> does not close <p>"}}

      assert parsed("<div><p></div>") ==
               {:error, %{line: 1, column: 9, message: "</div> does not close <p>"}}

      assert parsed("<.card><.button>Go</.card>") ==
               {:error, %{line: 1, column: 19, message: "</.card> does not close <.button>"}}
    end

    test "malformed eex does not crash the caller" do
      assert parsed("<%= if true do %>") ==
               {:error, %{line: 1, column: 1, message: "<%= if true do %> has no <% end %>"}}
    end

    test "an EEx block with no end is named as it is written, at its line and column" do
      assert parsed("<% if true do %><p>a</p>") ==
               {:error, %{line: 1, column: 1, message: "<% if true do %> has no <% end %>"}}

      assert parsed("<p>a</p>\n  <%= if @a do %>a<% else %>b") ==
               {:error, %{line: 2, column: 3, message: "<%= if @a do %> has no <% end %>"}}
    end

    # The `</div>` closes the element the block was opened in, so the block is the one left open.
    test "an EEx block left open inside an element is named, not the element's closing tag" do
      assert parsed("<div>\n<% if true do %>\n<p>a</p>\n</div>") ==
               {:error, %{line: 2, column: 1, message: "<% if true do %> has no <% end %>"}}

      assert parsed("<section><div><%= if @a do %>a<% else %>b</div></section>") ==
               {:error, %{line: 1, column: 15, message: "<%= if @a do %> has no <% end %>"}}
    end

    test "nil and empty templates give an empty tree" do
      assert {:ok, %Tree{nodes: nodes, roots: []}} = Tree.parse(nil)
      assert nodes == %{}
      assert {:ok, %Tree{roots: []}} = Tree.parse("")
    end

    test "parse!/1 raises with the reason" do
      assert_raise ArgumentError, ~r/unparseable template/, fn ->
        Tree.parse!("<div><span></div>")
      end
    end
  end

  describe "saved/2 — the tree a save writes into the page" do
    @palette [
      %{
        name: "acme-library",
        attrs: [
          %{"name" => "heading", "type" => "string", "opts" => %{}},
          %{"name" => "viewer", "type" => "string", "opts" => %{"canvas_only" => true}},
          %{"name" => "current_user", "type" => "any", "opts" => %{"default" => nil}}
        ]
      },
      %{name: "acme-card", attrs: [%{"name" => "title", "type" => "string", "opts" => %{}}]}
    ]

    defp saved(heex), do: heex |> Tree.parse!() |> Tree.saved(@palette) |> Serializer.serialize()

    test "a component that declares the visitor is handed the page's, and loses its canvas-only attribute" do
      out =
        saved(~s(<.component component_name="acme-library" heading="Yours" viewer="owner" />))

      assert out =~ ~s(current_user={assigns[:current_user]})
      assert out =~ ~s(heading="Yours")
      refute out =~ "viewer"
    end

    test "a visitor the author wrote is kept as written" do
      out = saved(~s(<.component component_name="acme-library" current_user={@buyer} />))

      assert out =~ ~s(current_user={@buyer})
      refute out =~ "assigns[:current_user]"
    end

    test "a component that does not declare it, or one the palette does not know, is left alone" do
      card = ~s(<.component component_name="acme-card" title="Hi" viewer="owner" />)
      unknown = ~s(<.component component_name="acme-unknown" viewer="owner" />)

      assert saved(card) == round_trip(card)
      assert saved(unknown) == round_trip(unknown)
    end
  end

  describe "structure" do
    setup do
      %{tree: Tree.parse!(~s(<section><h1>T</h1><div><p>body</p></div></section>))}
    end

    test "every node knows its parent and children", %{tree: tree} do
      [section_id] = tree.roots
      section = Tree.get(tree, section_id)

      assert section.parent_id == nil
      assert length(section.children) == 2

      for child_id <- section.children do
        assert Tree.get(tree, child_id).parent_id == section_id
      end
    end

    test "ancestors run nearest-first", %{tree: tree} do
      p = Enum.find(Tree.walk(tree), &(&1.tag == "p"))
      assert Enum.map(Tree.ancestors(tree, p.id), & &1.tag) == ["div", "section"]
    end

    test "path runs outermost-first and ends at the node", %{tree: tree} do
      p = Enum.find(Tree.walk(tree), &(&1.tag == "p"))
      assert Enum.map(Tree.path(tree, p.id), & &1.tag) == ["section", "div", "p"]
    end

    test "descendant? sees through nesting", %{tree: tree} do
      [section_id] = tree.roots
      p = Enum.find(Tree.walk(tree), &(&1.tag == "p"))

      assert Tree.descendant?(tree, section_id, p.id)
      refute Tree.descendant?(tree, p.id, section_id)
    end

    test "walk is document order", %{tree: tree} do
      assert Enum.map(Tree.walk(tree), & &1.tag) == [
               "section",
               "h1",
               nil,
               "div",
               "p",
               nil
             ]
    end

    test "index_of locates a node among its siblings", %{tree: tree} do
      [section_id] = tree.roots
      [first, second] = Tree.get(tree, section_id).children

      assert Tree.index_of(tree, first) == 0
      assert Tree.index_of(tree, second) == 1
    end
  end

  describe "Node" do
    test "generated ids match the persisted id format" do
      for _ <- 1..50 do
        assert Node.generate_id() =~ ~r/^n[a-z0-9]{8}$/
      end
    end

    test "component_name strips the leading dot" do
      assert ".card" |> node_with_tag(:component) |> Node.component_name() == "card"
      assert "MyApp.hero" |> node_with_tag(:component) |> Node.component_name() == "MyApp.hero"
      assert "div" |> node_with_tag(:tag) |> Node.component_name() == nil
    end

    test "slot_name strips the leading colon" do
      assert ":item" |> node_with_tag(:slot) |> Node.slot_name() == "item"
      assert "div" |> node_with_tag(:tag) |> Node.slot_name() == nil
    end

    test "container kinds hold children, leaf kinds do not" do
      for kind <- [:tag, :component, :slot] do
        assert Node.container?(Node.new(kind))
      end

      for kind <- [:text, :eex, :eex_block, :eex_comment, :html_comment] do
        refute Node.container?(Node.new(kind))
      end
    end

    test "attr_text flattens every value form" do
      node = Tree.parse!(~s(<div a="x" b={@y} c></div>)) |> then(&Tree.get(&1, hd(&1.roots)))

      assert Node.attr_text(node, "a") == "x"
      assert Node.attr_text(node, "b") == "@y"
      assert Node.attr_text(node, "c") == ""
      assert Node.attr_text(node, "missing") == nil
    end

    defp node_with_tag(tag, kind), do: Node.new(kind, tag: tag)
  end

  describe "Node.builder/1 — the boundary check" do
    test "accepts a well-formed node" do
      assert {:ok, node} = Node.builder(%{id: Node.generate_id(), kind: :tag, tag: "div"})
      assert node.kind == :tag
    end

    test "rejects a malformed id" do
      assert {:error, _errors} = Node.builder(%{id: "../../etc/passwd", kind: :tag})
      assert {:error, _errors} = Node.builder(%{id: "nUPPERCASE", kind: :tag})
      assert {:error, _errors} = Node.builder(%{id: "n123", kind: :tag})
    end

    test "rejects an unknown kind" do
      assert {:error, _errors} = Node.builder(%{id: Node.generate_id(), kind: :script_tag})
    end

    test "rejects a missing enforced field" do
      assert {:error, _errors} = Node.builder(%{kind: :tag})
      assert {:error, _errors} = Node.builder(%{id: Node.generate_id()})
    end
  end

  describe "Serializer" do
    test "to_heex formats and proves the output re-parses" do
      tree = Tree.parse!(~s(<div class="a"><p>x</p></div>))
      assert {:ok, heex} = Serializer.to_heex(tree)
      assert heex =~ ~s(<div class="a">)
      assert {:ok, _tree} = Tree.parse(heex)
    end

    test "formatting is idempotent — the second save is a no-op" do
      tree = Tree.parse!(~s(<div   class="a"  ><p>x</p></div>))
      {:ok, once} = Serializer.to_heex(tree)
      {:ok, twice} = once |> Tree.parse!() |> Serializer.to_heex()

      assert once == twice
    end

    test "serialize_node emits one subtree" do
      tree = Tree.parse!(~s(<section><p>x</p></section>))
      p = Enum.find(Tree.walk(tree), &(&1.tag == "p"))

      assert Serializer.serialize_node(tree, p.id) == "<p>x</p>"
    end

    test "an empty tree serializes to an empty string" do
      assert Serializer.serialize(Tree.new()) == ""
    end

    # `style-src-elem` refuses a `<style>` without the response's nonce, so a block an author wrote
    # would silently do nothing on the published page.
    test "a <style> is saved with the response's nonce" do
      tree = Tree.parse!(~s(<div><style>.x { color: red; }</style></div>))

      assert Serializer.serialize(tree) =~
               ~S|<style nonce={csp_nonce()}>.x { color: red; }</style>|

      assert {:ok, _reparsed} = Serializer.to_heex(tree)
    end

    test "a <style> that names a nonce already keeps its own" do
      tree = Tree.parse!(~s(<style nonce={@csp_nonce}>.x { color: red; }</style>))
      source = Serializer.serialize(tree)

      assert source =~ "nonce={@csp_nonce}"
      refute source =~ "csp_nonce()"
    end

    # A nonce would also admit a `src` from anywhere; behaviour belongs in a JS hook.
    test "a <script> is left as written" do
      tree = Tree.parse!(~S|<script>console.log(1)</script>|)

      refute Serializer.serialize(tree) =~ "nonce"
    end
  end

  describe "blank?/2" do
    test "a container with no children at all is blank" do
      tree = Tree.parse!(~s(<div></div>))
      div = Enum.find(Tree.walk(tree), &(&1.tag == "div"))

      assert Tree.blank?(tree, div.id)
    end

    # The one that matters. Taking the last thing out of a container leaves the indentation that used
    # to sit around it, so the node still has children and still renders nothing.
    test "a container holding only indentation is blank" do
      tree =
        Tree.parse!("""
        <div>
        </div>
        """)

      div = Enum.find(Tree.walk(tree), &(&1.tag == "div"))

      assert Tree.get(tree, div.id).children != []
      assert Tree.blank?(tree, div.id)
    end

    test "a container holding anything real is not blank" do
      tree = Tree.parse!(~s(<div>\n  <p>x</p>\n</div>))
      div = Enum.find(Tree.walk(tree), &(&1.tag == "div"))

      refute Tree.blank?(tree, div.id)
    end

    test "an empty document is blank at the root" do
      assert Tree.blank?(Tree.new(), :root)
      refute Tree.blank?(Tree.parse!(~s(<p>x</p>)), :root)
    end
  end

  # FORMATTING IS NOT STRUCTURE, but a text node cannot tell you which it is. `to_heex/1` indents,
  # and parsing that back turns the indentation into text nodes — so a flat document that has been
  # through the serializer once has a whitespace sibling before every element, and every plain
  # address shifts. Anything anchoring across that round trip needs the address that does not move.
  describe "content_address/2 and at_content_address/2" do
    defp formatted(tree) do
      {:ok, heex} = Serializer.to_heex(tree)
      Tree.parse!(heex)
    end

    defp tagged(tree, tag), do: Enum.find(Tree.walk(tree), &(&1.tag == tag))

    test "a plain address moves when the formatter runs; this one does not" do
      flat = Tree.parse!(~s(<div id="root"><h1>Title</h1><p>hello</p></div>))
      h1 = tagged(flat, "h1")

      pretty = formatted(flat)
      moved = tagged(pretty, "h1")

      assert Tree.address(flat, h1.id) == "0.0"

      assert Tree.address(pretty, moved.id) == "0.1",
             "the drift this exists for is gone; re-check"

      assert Tree.content_address(flat, h1.id) == Tree.content_address(pretty, moved.id)
    end

    test "an element is found again on the other side of the round trip" do
      flat = Tree.parse!(~s(<section><h1>Title</h1><p>hello</p><span>x</span></section>))
      span = tagged(flat, "span")
      address = Tree.content_address(flat, span.id)

      pretty = formatted(flat)

      assert found = Tree.at_content_address(pretty, address)
      assert Tree.get(pretty, found).tag == "span"
    end

    test "it round-trips through itself at every depth" do
      tree = Tree.parse!(~s(<div><section><ul><li>one</li><li>two</li></ul></section></div>))

      for node <- Tree.walk(tree), address = Tree.content_address(tree, node.id), address do
        assert Tree.at_content_address(tree, address) == node.id
      end
    end

    test "whitespace has no address of its own" do
      pretty = formatted(Tree.parse!(~s(<div><h1>Title</h1></div>)))

      blank =
        Enum.find(Tree.walk(pretty), &(&1.kind == :text and String.trim(&1.text || "") == ""))

      assert blank, "the formatter left no whitespace node; this test proves nothing"
      refute Tree.content_address(pretty, blank.id)
    end

    test "text that says something keeps its place" do
      tree = Tree.parse!(~s(<p>hello <strong>you</strong></p>))
      hello = Enum.find(Tree.walk(tree), &(&1.kind == :text and String.trim(&1.text || "") != ""))

      assert Tree.content_address(tree, hello.id) == "0.0"
      assert Tree.at_content_address(tree, "0.1") == tagged(tree, "strong").id
    end

    test "a path past the end of a child list answers nothing, never the nearest sibling" do
      tree = Tree.parse!(~s(<div><h1>Title</h1></div>))

      refute Tree.at_content_address(tree, "0.4")
      refute Tree.at_content_address(tree, "9")
      refute Tree.at_content_address(tree, nil)
      refute Tree.at_content_address(tree, "")
    end

    test "an unknown id has no address" do
      refute Tree.content_address(Tree.parse!(~s(<p>x</p>)), "nzzzzzzzz")
    end
  end

  # AN INDEX ONLY MEANS SOMETHING WHEN BOTH DOCUMENTS AGREE ABOUT THE SHAPE. This is what stops a
  # position from quietly naming the neighbour after the document changed underneath it.
  describe "same_shape_at?/3" do
    test "a document that only changed what is inside its elements still agrees" do
      was = Tree.parse!(~s(<div><h1>Old</h1><p class="a">hello</p></div>))
      now = Tree.parse!(~s(<div><h1>New and longer</h1><p class="b">hello there</p></div>))

      assert Tree.same_shape_at?(was, now, "0.0")
      assert Tree.same_shape_at?(was, now, "0.1")
    end

    test "a sibling added above the address makes it disagree" do
      was = Tree.parse!(~s(<div><p>B</p></div>))
      now = Tree.parse!(~s(<div><p>A</p><p>B</p></div>))

      refute Tree.same_shape_at?(was, now, "0.0")
    end

    test "a sibling removed above the address makes it disagree" do
      was = Tree.parse!(~s(<ul><li>one</li><li>two</li><li>three</li></ul>))
      now = Tree.parse!(~s(<ul><li>two</li><li>three</li></ul>))

      refute Tree.same_shape_at?(was, now, "0.1")
    end

    test "a change deep in the path is caught, not only at the end" do
      was = Tree.parse!(~s(<div><section><p>x</p></section></div>))
      now = Tree.parse!(~s(<div><header></header><section><p>x</p></section></div>))

      refute Tree.same_shape_at?(was, now, "0.0.0")
    end

    test "a different tag at the address disagrees" do
      was = Tree.parse!(~s(<div><p>x</p></div>))
      now = Tree.parse!(~s(<div><section>x</section></div>))

      refute Tree.same_shape_at?(was, now, "0.0")
    end

    test "indentation is not shape, so a re-format still agrees" do
      was = Tree.parse!(~s(<div><h1>Title</h1><p>hello</p></div>))
      {:ok, heex} = Serializer.to_heex(was)
      now = Tree.parse!(heex)

      assert Tree.same_shape_at?(was, now, "0.1")
    end

    test "a document compared with itself always agrees" do
      tree = Tree.parse!(~s(<div><section><ul><li>one</li><li>two</li></ul></section></div>))

      for node <- Tree.walk(tree), address = Tree.content_address(tree, node.id), address do
        assert Tree.same_shape_at?(tree, tree, address)
      end
    end

    test "no address is not an agreement" do
      tree = Tree.parse!(~s(<p>x</p>))

      refute Tree.same_shape_at?(tree, tree, nil)
      refute Tree.same_shape_at?(tree, tree, "0.9")
      refute Tree.same_shape_at?(tree, tree, "-1")
    end
  end

  # A NODE HOLDS WHAT THE AUTHOR TYPED, and the editor's save path is tree, serialize, re-parse. A
  # double quote written back between double quotes closes the attribute early, so the re-parse fails
  # — and that does not surface as a rejected keystroke. The op is recorded and the history entry is
  # written, then the draft quietly stops being saved while the editor goes on saying it saved. A
  # regex in `pattern` and a quotation in a success message are both ordinary things to type.
  describe "an attribute value that contains a double quote" do
    defp quoted_round_trip(value) do
      {:ok, tree} = Tree.parse(~s(<input type="text" />))
      node = tree |> Tree.walk() |> Enum.find(&(&1.tag == "input"))
      {:ok, tree} = Tree.set_attr(tree, node.id, "pattern", {:string, value})

      source = Serializer.serialize(tree)

      case Tree.parse(source) do
        {:ok, back} ->
          read = back |> Tree.walk() |> Enum.find(&(&1.tag == "input")) |> Node.attr("pattern")
          {source, read}

        {:error, reason} ->
          flunk("re-parse failed for #{inspect(value)}: #{inspect(reason)}\n#{source}")
      end
    end

    test "survives being written back out and read in again" do
      {_source, read} = quoted_round_trip(~s(^a"b$))

      assert read == {:string, ~s(^a"b$)}
    end

    test "and the source it is written into stays parseable" do
      {source, _read} = quoted_round_trip(~s(Thanks — we'll be "in touch"))

      assert source =~ "&quot;"
      refute source =~ ~s(pattern="Thanks — we'll be ")
    end

    test "a value with no quote is written exactly as it was" do
      {source, read} = quoted_round_trip("[0-9]{3}")

      assert source =~ ~s(pattern="[0-9]{3}")
      assert read == {:string, "[0-9]{3}"}
    end

    # Stable in both directions, so an author who really did type the entity keeps it and a value
    # does not gain an escape every time it is saved.
    test "and any number of round trips changes nothing" do
      once = quoted_round_trip(~s(a"b)) |> elem(1) |> elem(1)
      twice = quoted_round_trip(once) |> elem(1) |> elem(1)

      assert once == ~s(a"b)
      assert twice == once
    end
  end

  # THE ROUND TRIP THAT WAS ONE-WAY. `Serializer.computed_class/4` has always been able to WRITE an
  # override onto a node whose class is an expression; nothing could read it back, so the inspector
  # showed the field empty and the next save wrapped the list again — keeping the stale utility
  # beside the new one at equal specificity, where the old value can win.
  describe "a style override on a class written as a list" do
    defp restyled(markup, value) do
      {:ok, tree} = Tree.parse(markup)
      node = tree |> Tree.walk() |> Enum.find(&(&1.kind == :tag))
      {:ok, tree} = Tree.set_style(tree, node.id, :base, "width", value)
      Serializer.serialize(tree)
    end

    test "is lifted back out on the next parse" do
      {:ok, tree} = Tree.parse(~S|<div class={["w-[1000px]", "text-sm"]}>x</div>|)
      node = tree |> Tree.walk() |> Enum.find(&(&1.kind == :tag))

      assert node.meta[:styles] == %{base: %{"width" => "1000px"}}
      assert node.attrs == [{"class", {:expr, ~S|["text-sm"]|}}]
    end

    test "replaces rather than accumulating, however many times it is edited" do
      once = restyled(~S|<div class={["p-2", @flag && "x"]}>hi</div>|, "1000px")
      twice = restyled(once, "900px")
      thrice = restyled(twice, "800px")

      assert String.trim(thrice) == ~S|<div class={["p-2", @flag && "x", "w-[800px]"]}>hi</div>|

      refute thrice =~ "1000px", "an earlier width survived and can still win the cascade"
      refute thrice =~ "w-[900px]"
      refute thrice =~ "[[", "the list was wrapped instead of extended"
    end

    test "and the author's own elements keep their place" do
      out = restyled(~S|<div class={["p-2", @flag && "x"]}>hi</div>|, "1000px")

      assert out =~ ~S|"p-2", @flag && "x"|
    end

    # AN IMPORTANT UTILITY IS STILL ONE OF OURS. A component's override is written with a bang so it
    # beats the kit's own rules from inside its template, and nothing stripped it on the way back —
    # so every kit component wrote its override, replaced it correctly on the next edit, and showed
    # the field empty ever after. Reported as a width going missing on reopen; this is the half of
    # that which is real for components rather than for breakpoints.
    test "a component's important override is read back" do
      {:ok, tree} =
        Tree.parse(
          ~S|<.component component_name="chelekom-card" site="Global" class="shadow p-[8px]!" />|
        )

      node = tree |> Tree.walk() |> Enum.find(&(&1.kind == :component))

      assert node.meta[:styles] == %{base: %{"padding" => "8px"}}
      assert node.attrs |> List.keyfind("class", 0) == {"class", {:string, "shadow"}}
    end

    # AND A PLAIN TAG'S BANG IS THE AUTHOR'S. Lifting it would re-emit it without the bang, which
    # changes what it means, so a tag keeps it verbatim.
    test "a tag's own important class is left alone" do
      {:ok, tree} = Tree.parse(~S|<div class="p-[8px]!">x</div>|)
      node = tree |> Tree.walk() |> Enum.find(&(&1.kind == :tag))

      assert node.meta[:styles] == %{}
      assert node.attrs == [{"class", {:string, "p-[8px]!"}}]
    end

    # `class={@variant}` IS the class and is not ours to take apart — the old wrapping behaviour is
    # still right for it, because there is nothing to extend.
    test "an expression that is not a list is still wrapped, not rewritten" do
      out = restyled(~S|<div class={@variant}>hi</div>|, "1000px")

      assert String.trim(out) == ~S|<div class={[@variant, "w-[1000px]"]}>hi</div>|
    end

    # AND THE WRAP HAS TO BE ELIXIR. `class={if @x, do: "a", else: "b"}` ends in a keyword list
    # written without brackets, so the utility appended after it was a syntax error: one slider move
    # and the page could no longer be saved at all. The wrap is read back before it is kept, and
    # every later edit has to stay readable too or the stale width comes back beside the new one.
    test "and an expression a comma cannot follow is wrapped in something that still parses" do
      once = restyled(~S|<div class={if @x, do: "a", else: "b"}>hi</div>|, "1000px")
      twice = restyled(once, "900px")

      assert CodeCheck.template(once) == :ok
      assert CodeCheck.template(twice) == :ok

      assert twice =~ "w-[900px]"
      assert twice =~ "@x"
      refute twice =~ "w-[1000px]", "an earlier width survived and can still win the cascade"
    end

    # AND AN EXPRESSION THAT IS NOT ELIXIR KEEPS THE CLASS IT HAS. The attribute row takes whatever
    # the author types, half-finished expressions included; a utility appended to one is a guess,
    # and the guess writes over the only copy of what they were in the middle of typing.
    test "and an expression nothing can be added to keeps the class it has" do
      out = restyled(~S|<div class={@variant ++}>hi</div>|, "1000px")

      assert String.trim(out) == ~S|<div class={@variant ++}>hi</div>|
    end
  end
end
